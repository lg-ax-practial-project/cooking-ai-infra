# 비유: 택배 기사 출입
# - OIDC 공급자 = 아파트 관리실에 "GitHub 택배사 신분증은 믿는다"고 등록해 두는 것
# - 신뢰 정책 = "그 택배사 직원 중에서도 우리 팀 모노레포의 main 브랜치 담당만 들어온다"는 출입 조건
# - 권한 정책 = 들어와서 할 수 있는 일은 ECR 창고 한 곳에 상자(이미지) 넣기뿐
# - 출입증(액세스 키)을 미리 나눠 주지 않고, 올 때마다 1시간짜리 임시 출입증을 발급해요.
# ===== GitHub Actions OIDC: 액세스 키 없이 GitHub Actions가 AWS 임시 자격 증명을 받게 함 =====
locals {
  # 이 저장소는 immutable subject 사용: sub에 조직·저장소 숫자 ID가 붙음 (이름이 바뀌어도 ID는 고정, 공개 값)
  # 확인: gh api repos/lg-ax-practial-project/one-shot-one-cook/actions/oidc/customization/sub
  github_repo = "lg-ax-practial-project@353749703/one-shot-one-cook@1480173422"
}

# GitHub을 신분 발급자로 AWS 계정에 등록 (계정당 URL 하나만 가능)
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"] # 토큰의 aud 값. AWS STS용으로 발급된 토큰만 받음
  # thumbprint_list 생략: AWS provider 6.x에서는 선택 항목이고, AWS가 GitHub 인증서를 직접 검증함
}

# 신뢰 정책: "누가 이 역할을 빌릴 수 있는가"
data "aws_iam_policy_document" "github_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated" # 외부 신분 발급자(OIDC)를 통한 접근
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    # 토큰이 AWS STS용으로 발급됐는지 확인
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # 팀 모노레포의 main 브랜치에서 돈 작업만 허용 (PR·포크·다른 브랜치는 거부)
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${local.github_repo}:ref:refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "github_ecr_push" {
  name               = "cooking-ai-github-ecr-push"
  assume_role_policy = data.aws_iam_policy_document.github_assume.json
  # 한글 설명: GitHub Actions main 브랜치가 백엔드 이미지를 ECR에 push할 때 쓰는 역할
  description = "GitHub Actions (main) pushes backend images to ECR"
}

# 권한 정책: "빌린 역할로 무엇을 할 수 있는가"
data "aws_iam_policy_document" "github_ecr_push" {
  # 로그인 토큰 발급은 특정 저장소로 범위를 줄일 수 없는 API라 * 가 필수 (AWS 문서 기준)
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  # 실제 push는 우리 ECR 저장소 하나로만 제한
  statement {
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
      "ecr:BatchGetImage",
      "ecr:DescribeImages",
    ]
    resources = [aws_ecr_repository.backend.arn]
  }
}

resource "aws_iam_role_policy" "github_ecr_push" {
  name   = "ecr-push-backend"
  role   = aws_iam_role.github_ecr_push.id
  policy = data.aws_iam_policy_document.github_ecr_push.json
}

# ===== W5-1: 웹 배포 역할 - 출입 조건은 ECR 역할과 같음(main 브랜치), 할 수 있는 일은 웹 버킷 올리기 + CloudFront 캐시 비우기뿐 =====
resource "aws_iam_role" "github_web_deploy" {
  name               = "cooking-ai-github-web-deploy"
  assume_role_policy = data.aws_iam_policy_document.github_assume.json # 위의 신뢰 정책 재사용 (모노레포 main만)
  # 한글 설명: GitHub Actions main 브랜치가 웹 빌드를 S3에 올리고 CloudFront 캐시를 비울 때 쓰는 역할
  description = "GitHub Actions (main) deploys web build to S3 and invalidates CloudFront"
}

# 권한 정책: 웹 버킷 하나 + 배포 하나로만 범위 제한
data "aws_iam_policy_document" "github_web_deploy" {
  # s3 sync가 이미 올라간 파일과 비교하려면 목록 조회 필요 -> 대상은 "버킷 자체"
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.web.arn]
  }

  # 파일 올리기·지우기(sync --delete) → 대상은 "버킷 안 객체" (ARN 뒤 /*)
  statement {
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.web.arn}/*"]
  }

  # 새 화면이 바로 보이도록 캐시 무효화 -> 우리 CloudFront 배포 하나만
  statement {
    actions   = ["cloudfront:CreateInvalidation"]
    resources = [aws_cloudfront_distribution.web.arn]
  }
}

resource "aws_iam_role_policy" "github_web_deploy" {
  name   = "web-deploy"
  role   = aws_iam_role.github_web_deploy.id
  policy = data.aws_iam_policy_document.github_web_deploy.json
}

# W5-2에서 GitHub Secret에 넣은 역할 ARN (계정 번호 포함 -> 화면에서만 보고 채팅·문서에 붙이지 않기)
output "github_web_deploy_role_arn" {
  value = aws_iam_role.github_web_deploy.arn
}
