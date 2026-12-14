# ===== H24: 김민 RDS 접속 통로 (목적지 고정 세션 문서 + 그것만 쓸 수 있는 IAM 사용자) =====
# 목적지를 RDS 5432로 고정한 포트 포워딩 문서 (사용자는 내 PC 포트 번호만 고를 수 있음)
resource "aws_ssm_document" "rds_tunnel" {
  name            = "cooking-ai-rds-tunnel"
  document_type   = "Session"
  document_format = "JSON"
  content = jsonencode({
    schemaVersion = "1.0"
    description   = "Port forward to RDS 5432 only"
    sessionType   = "Port"
    parameters = {
      localPortNumber = { type = "String", description = "Local port", default = "15432" }
    }
    properties = {
      type            = "LocalPortForwarding"
      host            = aws_db_instance.main.address # 고정: 바꿀 수 있는 입력값이 아님
      portNumber      = "5432"                       # 고정
      localPortNumber = "{{ localPortNumber }}"
    }
  })
}

# ===== 김민 RDS 접속용 IAM 사용자 (12/16 동결 뒤 카탈로그 수정) =====
# 할 수 있는 일: 위 고정 문서로 백엔드를 거쳐 RDS 5432 통로를 열고 닫는 것뿐. 콘솔 비밀번호 없음.
# 접속 키는 state에 남지 않게 Terraform이 아니라 CLI로 따로 만든다.
resource "aws_iam_user" "db_tunnel" {
  name = "cooking-ai-db-tunnel"
  tags = { Purpose = "RDS port forwarding for catalog maintenance" }
}

resource "aws_iam_user_policy" "db_tunnel" {
  name = "rds-port-forward-only"
  user = aws_iam_user.db_tunnel.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # 백엔드 인스턴스 + 목적지 고정 문서, 이 조합으로만 세션 시작
        Sid    = "StartRdsTunnelOnBackendOnly"
        Effect = "Allow"
        Action = "ssm:StartSession"
        Resource = [
          aws_instance.backend.arn,
          aws_ssm_document.rds_tunnel.arn,
        ]
        Condition = {
          # 문서 권한 검사 강제: 기본 셸 세션·AWS 공용 문서는 거부됨
          BoolIfExists = { "ssm:SessionDocumentAccessCheck" = "true" }
        }
      },
      {
        # 자기가 연 세션(+백엔드 대상)만 다시 연결·종료·데이터 채널 열기. AWS 권장: 세션 시스템 태그로 판별
        # (session/사용자이름-* 접두사 방식은 이름이 겹치는 다른 사용자·역할 세션까지 일치할 수 있음)
        Sid      = "ManageOwnSessions"
        Effect   = "Allow"
        Action   = ["ssm:TerminateSession", "ssm:ResumeSession", "ssmmessages:OpenDataChannel"]
        Resource = "arn:aws:ssm:${local.region}:${local.account_id}:session/*"
        Condition = {
          StringEquals = {
            "ssm:resourceTag/aws:ssmmessages:session-id" = "$${aws:userid}"
            "ssm:resourceTag/aws:ssmmessages:target-id"  = aws_instance.backend.id
          }
        }
      },
    ]
  })
}
