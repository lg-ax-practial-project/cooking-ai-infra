# ===== 백엔드 Docker 이미지 저장소 (API·Celery 워커 공용 이미지) =====
resource "aws_ecr_repository" "backend" {
  name                 = local.ecr_backend_repo # iam.tf의 locals 값 = "cooking-ai-backend"
  image_tag_mutability = "IMMUTABLE"            # 한 번 올린 태그는 덮어쓰기 금지 (커밋 SHA 태그 원칙)

  # 이미지를 올릴 때마다 알져진 취약점(CVE) 자동 검사
  image_scanning_configuration {
    scan_on_push = true
  }

  tags = { Name = "cooking-ai-backend" }
}

# ===== 태그 이미지 20개 보관 + 태그 없는 이미지 7일 후 삭제 =====
resource "aws_ecr_lifecycle_policy" "backend" {
  repository = aws_ecr_repository.backend.name

  # jsonencode: HCL 값을 JSON 문자열로 바꿔 줌 (따옴표·쉼표 실수 방지)
  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Keep last 20 tagged images" # 설명: 태그 붙은 이미지(index) 최근 20개 보관
        selection = {
          tagStatus      = "tagged"             # 태그 있는 이미지만 대상
          tagPatternList = ["*"]                # 어떤 태그든 (커밋 SHA 태그 전부)
          countType      = "imageCountMoreThan" # 개수가 기준을 넘으면
          countNumber    = 20                   # push 20번분 보관 → 직전 이미지도 최근 20번 push 안이면 보존
        }
        action = { type = "expire" } # 오래된 것부터 삭제
      },
      {
        rulePriority = 2
        description  = "Expire untagged images after 7 days" # 설명: 태그 없는 이미지는 7일 후 삭제
        selection = {
          tagStatus   = "untagged"         # 태그 없는 하위 이미지
          countType   = "sinceImagePushed" # push된 뒤 지난 기간 기준
          countUnit   = "days"
          countNumber = 7
        }
        action = { type = "expire" } # index가 아직 가리키는 하위 이미지는 AWS가 지우지 않음
      }
    ]
  })
}