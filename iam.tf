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

# ===== 공통 값 =====
# 현재 로그인한 계정 번호·리전을 실행 시점에 조회 (코드에 계정 번호를 직접 쓰지 않기 위함)
data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  ecr_backend_repo = "cooking-ai-backend" # 7단계 ECR 저장소 이름과 같아야 함 (API·Celery 워커 공용 이미지)
  region           = data.aws_region.current.region
  account_id       = data.aws_caller_identity.current.account_id
}

# ===== Jenkins EC2 역할 =====
resource "aws_iam_role" "jenkins" {
  name               = "cooking-ai-jenkins-ec2"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json # 6-1의 EC2 신뢰 정책 재사용
  tags               = { Name = "cooking-ai-jenkins-ec2" }
}

# 권한 1: SSM 접속 받기 (담당자가 포트 포워딩으로 Jenkins 화면에 접속)
resource "aws_iam_role_policy_attachment" "jenkins_ssm" {
  role       = aws_iam_role.jenkins.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# 권한 2: 배포에 필요한 최소 권한 (직접 작성)
data "aws_iam_policy_document" "jenkins_deploy" {
  # 백엔드 ECR 저장소 하나에서만 이미지 목록·정보 조회 (새 digest 감지용)
  statement {
    sid       = "ReadBackendImages"
    actions   = ["ecr:DescribeImages", "ecr:ListImages"]
    resources = ["arn:aws:ecr:${local.region}:${local.account_id}:repository/${local.ecr_backend_repo}"]
  }

  # H21: 배포 전 OS 패키지 취약점 차단 - 같은 백엔드 저장소에서 목차(manifest)와 스캔 결과만 읽기
  # (이미지 내용 다운로드 권한 GetDownloadUrlForLayer는 주지 않음)
  statement {
    sid       = "ReadBackendScanResults"
    actions   = ["ecr:BatchGetImage", "ecr:DescribeImageScanFindings"]
    resources = ["arn:aws:ecr:${local.region}:${local.account_id}:repository/${local.ecr_backend_repo}"]
  }

  # 배포 명령은 Role=backend 태그가 붙은 EC2에만 보낼 수 있음
  statement {
    sid       = "SendCommandToBackendOnly"
    actions   = ["ssm:SendCommand"]
    resources = ["arn:aws:ec2:${local.region}:${local.account_id}:instance/*"]

    condition {
      test     = "StringEquals"
      variable = "ssm:resourceTag/Role" # EC2의 Role 태그 값 검사
      values   = ["backend"]
    }
  }

  # 실행할 수 있는 명령 문서는 셸 스크립트 실행용 AWS 기본 문서 하나만
  statement {
    sid       = "UseRunShellScriptOnly"
    actions   = ["ssm:SendCommand"]
    resources = ["arn:aws:ssm:${local.region}::document/AWS-RunShellScript"]
  }

  # 보낸 명령의 결과 확인 (이 동작은 리소스 범위 지정을 지원하지 않아 "*")
  statement {
    sid       = "ReadCommandResult"
    actions   = ["ssm:GetCommandInvocation", "ssm:ListCommandInvocations"]
    resources = ["*"]
  }

  # 백엔드 비밀값은 Jenkins가 읽지 못하게 명시적 거부 (AmazonSSMManagedInstanceCore의 GetParameter "*" 허용을 덮어씀, Deny가 항상 우선)
  statement {
    sid     = "DenyBackendSecrets"
    effect  = "Deny"
    actions = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
    resources = [
      "arn:aws:ssm:${local.region}:${local.account_id}:parameter/cooking-ai/backend",   # 경로 단위 조회(GetParametersByPath) 대상
      "arn:aws:ssm:${local.region}:${local.account_id}:parameter/cooking-ai/backend/*", # 개별 파라미터
    ]
  }
}

resource "aws_iam_role_policy" "jenkins_deploy" {
  name   = "cooking-ai-jenkins-deploy"
  role   = aws_iam_role.jenkins.id
  policy = data.aws_iam_policy_document.jenkins_deploy.json
}

# 인스턴스 프로파일 (20단계에서 Jenkins EC2에 연결)
resource "aws_iam_instance_profile" "jenkins" {
  name = "cooking-ai-jenkins-ec2"
  role = aws_iam_role.jenkins.name
}