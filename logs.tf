# ===== H17: 백엔드 컨테이너 로그 보관 (CloudWatch Logs) =====
# 배포 때마다 컨테이너가 바뀌어도 로그가 남도록 서버 밖(CloudWatch)에 모은다
resource "aws_cloudwatch_log_group" "backend" {
  name              = "/cooking-ai/backend" # 로그 그룹 이름 (장부함)
  retention_in_days = 7                     # 7일 지나면 자동 삭제 → 무료 5GB 안에서 유지
  tags              = { Name = "cooking-ai-backend-logs" }
}

# 백엔드 EC2가 이 로그 그룹 하나에만 로그를 쓸 수 있게 하는 최소 권한 (* 금지)
data "aws_iam_policy_document" "backend_logs" {
  statement {
    sid       = "WriteBackendLogsOnly"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"] # 칸 만들기 + 로그 줄 보내기만
    resources = ["${aws_cloudwatch_log_group.backend.arn}:*"] # 이 로그 그룹 안의 스트림만
  }
}

# 위 권한을 기존 백엔드 EC2 역할에 붙임 (iam.tf의 aws_iam_role.backend)
resource "aws_iam_role_policy" "backend_logs" {
  name   = "cooking-ai-backend-logs"
  role   = aws_iam_role.backend.id
  policy = data.aws_iam_policy_document.backend_logs.json
}