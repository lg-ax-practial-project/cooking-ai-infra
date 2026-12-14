# ===== Backend 보안 그룹: 허용 목록 IP에서 8080만 들어올 수 있고, SSH(22)는 없음 =====
resource "aws_security_group" "backend" {
  name = "cooking-ai-backend-sg"
  # 설명: 허용된 IP 대역에서만 백엔드 API 8080만 들어올 수 있고, SSH(22)는 없음
  # (보안 그룹 description은 AWS로 전송되므로 영문 숫자 일부 기호만 가능)
  description = "Backend API 8080 from allowed CIDRs only, no SSH"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "cooking-ai-backend-sg" }
}

# # 인바운드 : backend_allowed_cidrs 목록의 IP마다 8080 허용 규칙을 하나씩 만든다.
# resource "aws_vpc_security_group_ingress_rule" "backend_8080" {
#   for_each = toset(var.backend_allowed_cidrs) # 목록 → 집합으로 바꿔 IP마다 반복

#   security_group_id = aws_security_group.backend.id
#   # 설명: 허용된 IP 대역에서 오는 백엔드 API 요청
#   description = "Backend API from allowed CIDR"
#   ip_protocol = "tcp"
#   from_port   = 8080
#   to_port     = 8080
#   cidr_ipv4   = each.value # 이번 반복의 IP (예: 학원IP/32)
# }
# 12/14 비활성화: 8080 인바운드는 CloudFront VPC 오리진(cloudfront.tf backend_from_cloudfront)만. 개발용 IP 직접 허용은 7일 사용 0건이라 닫음. 비상 시 위 주석을 풀고(variables.tf 변수도) apply하면 복구

# 아웃바운드: 밖으로 나가는 HTTPS(443)만 허용 (ECR 이미지 받기, SSM 통신, 외부 AI API 호출)
resource "aws_vpc_security_group_egress_rule" "backend_https" {
  security_group_id = aws_security_group.backend.id
  # 설명: ECR, SSM, AI API로 나가는 HTTPS
  description = "HTTPS out for ECR, SSM, AI API"
  ip_protocol = "tcp"
  from_port   = 443
  to_port     = 443
  cidr_ipv4   = "0.0.0.0/0" # 나가는 목적지 = 인터넷 전체. 들어오는 규칙이 아니라 노출 금지 규칙과 무관
}

# 아웃바운드: 학원 PostgreSQL(3310)로 나가는 연결 (도메인이라 IP가 바뀔 수 있어 목적지는 전체, 포트만 제한)
resource "aws_vpc_security_group_egress_rule" "backend_db" {
  security_group_id = aws_security_group.backend.id
  # 설명: 학원 PostgreSQL 접속
  description = "Academy PostgreSQL out"
  ip_protocol = "tcp"
  from_port   = 3310
  to_port     = 3310
  cidr_ipv4   = "0.0.0.0/0" # 나가는 목적지. 인바운드가 아니므로 8080·22 공개 금지 규칙과 무관
}

# ===== Jenkins 보안 그룹: 인바운드 없음. 관리 화면은 SSM 포트 포워딩으로만 접속 =====
resource "aws_security_group" "jenkins" {
  name = "cooking-ai-jenkins-sg"
  # 설명: 인바운드 없음, 관리 접속은 SSM 포트 포워딩
  description = "Jenkins no inbound, admin via SSM port forwarding"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "cooking-ai-jenkins-sg" }
}

# 아웃바운드: HTTPS(443)만 허용 (ECR 조회, SSM 명령 전송, Jenkins 플러그인 다운로드)
resource "aws_vpc_security_group_egress_rule" "jenkins_https" {
  security_group_id = aws_security_group.jenkins.id
  # 설명: ECR, SSM, 플러그인 다운로드로 나가는 HTTPS
  description = "HTTPS out for ECR, SSM, plugins"
  ip_protocol = "tcp"
  from_port   = 443
  to_port     = 443
  cidr_ipv4   = "0.0.0.0/0"
}

# 이름만 바꾼 리소스 : Terraform에게 "같은 리소스, 이름만 변경"이라고 알려 AWS에서 지우고 다시 만들지 않게 함
moved {
  from = aws_security_group.Jenkins
  to   = aws_security_group.jenkins
}

moved {
  from = aws_vpc_security_group_egress_rule.jenkins
  to   = aws_vpc_security_group_egress_rule.jenkins_https
}

# ===== RDS 보안 그룹: 백엔드 EC2 보안 그룹에서 오는 5432만 허용 (CIDR 개방 없음) =====
resource "aws_security_group" "rds" {
  name        = "cooking-ai-rds-sg"
  description = "PostgreSQL 5432 from backend SG only"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "cooking-ai-rds-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "rds_from_backend" {
  security_group_id            = aws_security_group.rds.id
  description                  = "PostgreSQL from backend EC2"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.backend.id # IP가 아니라 "백엔드 SG를 단 서버"만
}

# 백엔드 아웃바운드 : RDS로 나가는 5432 (목적지를 RDS SG로 한정)
resource "aws_vpc_security_group_egress_rule" "backend_rds" {
  security_group_id            = aws_security_group.backend.id
  description                  = "PostgreSQL to RDS"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.rds.id
}
