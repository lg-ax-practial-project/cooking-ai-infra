# ===== 신뢰 정책: "EC2 서비스만 이 역할을 맡을 수 있다" =====
# data 블록은 AWS에 아무것도 만들지 않고 정책 JSON만 계산한다
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"] # 역할을 맡는(임시 자격 증명을 받는) 동작

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"] # 맡을 수 있는 주체 = EC2 서비스
    }
  }
}

# ===== 백엔드 EC2 역할 =====
resource "aws_iam_role" "backend" {
  name               = "cooking-ai-backend-ec2"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json # 위 신뢰 정책을 JSON으로 넣음
  tags               = { Name = "cooking-ai-backend-ec2" }
}

# 권한 1: SSM 접속 Run Command 받기 (SSH 대신 쓰는 접속 경로)
resource "aws_iam_role_policy_attachment" "backend_ssm" {
  role       = aws_iam_role.backend.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# 권한 2: ECR에서 Docker 이미지 받기(pull)만. push. 삭제는 불가
resource "aws_iam_role_policy_attachment" "backend_ecr_pull" {
  role       = aws_iam_role.backend.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPullOnly"
}

# 인스턴스 프로파일: 역할을 EC2에 붙이기 위한 껍데기 (18단계에서 EC2에 연결)
resource "aws_iam_instance_profile" "backend" {
  name = "cooking-ai-backend-ec2"
  role = aws_iam_role.backend.name
}