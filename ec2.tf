# ===== 18단계: Backend EC2 + 고정 공인 IP(EIP) =====
# 최신 Amazon Linux 2023 AMI ID를 AWS 공개 파라미터에서 조회 (x86_64: GitHub Actions가 빌드한 이미지와 같은 CPU 구조)
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_instance" "backend" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = "t3.small"                                     # 17단계 결정: 2GB + 스왑 2GB
  subnet_id              = aws_subnet.public_a.id                         # 퍼블릭 서브넷 (NAT 없이 인터넷으로 나가기 위해)
  vpc_security_group_ids = [aws_security_group.backend.id]                # 8080 허용 목록만, SSH 없음
  iam_instance_profile   = aws_iam_instance_profile.backend.name          # SSM 접속 + ECR pull + 파라미터 읽기
  user_data              = file("${path.module}/scripts/backend-init.sh") # 첫 부팅 때 1회 실행

  # 메타데이터는 토큰 방식 (IMDSv2)만 허용 :SSRF로 역할 자격 증명이 새는 것을 막음
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1 # 토큰 응답이 서버 본체까지만 닿음 → Docker 컨테이너(한 걸음 더)는 서버 권한증을 못 받음
  }

  # 디스크: gp3 20GB, 암호화 (Docker 이미지 여러 개를 받을 공간)
  root_block_device {
    volume_type = "gp3"
    volume_size = 20
    encrypted   = true
  }

  # CPU 크레딧이 떨어지면 느려질 뿐 추가 요금 없음 (기본값 unlimited는 추가 과금 가능)
  credit_specification {
    cpu_credits = "standard"
  }

  # 새 AMI가 나와도 서버를 교체하지 않음 (교체는 의도할 때만)
  lifecycle {
    ignore_changes = [ami]
  }

  tags = {
    Name = "cooking-ai-backend"
    Role = "backend" # Jenkins의 SendCommand 허용 조건 (6단계 IAM)이 이 태그를 검사함
  }
}

# 고정 공인 IP: 서버를 껐다 켜도 주소 유지 (프론트 API_BASE_URL, 학원 DB 허용 목록에 사용)
resource "aws_eip" "backend" {
  domain   = "vpc"
  instance = aws_instance.backend.id
  tags     = { Name = "cooking-ai-backend-eip" }
}

# ===== 20단계: Jenkins EC2 (고정 IP 없음, 관리 화면은 SSM 포트 포워딩으로만) =====
resource "aws_instance" "jenkins" {
  ami                    = data.aws_ssm_parameter.al2023.value            # 백엔드와 같은 최신 AL2023 AMI
  instance_type          = "t3.small"                                     # 17단계 결정: 2GB + 스왑 2GB
  subnet_id              = aws_subnet.public_a.id                         # 퍼블릭 서브넷: 자동 공인 IP로 인터넷에 나감 (NAT 없음)
  vpc_security_group_ids = [aws_security_group.jenkins.id]                # 인바운드 없음, 아웃바운드 443만
  iam_instance_profile   = aws_iam_instance_profile.jenkins.name          # SSM 접속 + ECR 조회 + 백엔드에만 SendCommand
  user_data              = file("${path.module}/scripts/jenkins-init.sh") # 첫 부팅 때 Java·Jenkins 설치

  # 메타데이터는 토큰 방식(IMDSv2)만 허용
  metadata_options {
    http_tokens = "required"
  }

  # 디스크: gp3 20GB, 암호화 (JENKINS_HOME: Job 설정·빌드 기록·플러그인)
  root_block_device {
    volume_type = "gp3"
    volume_size = 20
    encrypted   = true
  }

  # CPU 크레딧이 떨어지면 느려질 뿐 추가 요금 없음
  credit_specification {
    cpu_credits = "standard"
  }

  # 새 AMI가 나와도 서버를 교체하지 않음 (JENKINS_HOME이 사라지지 않게)
  lifecycle {
    ignore_changes = [ami]
  }

  tags = {
    Name = "cooking-ai-jenkins"
    Role = "jenkins" # 백엔드의 Role=backend와 구분 (Jenkins는 SendCommand 대상이 아님)
  }
}
