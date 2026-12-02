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

# ===== 수명 주기 정책: 최근 20개만 남기고 오래된 이미지는 자동 삭제 =====
resource "aws_ecr_lifecycle_policy" "backend" {
  repository = aws_ecr_repository.backend.name

  # jsonencode: HCL 값을 JSON 문자열로 바꿔 줌 (따옴표·쉼표 실수 방지)
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep last 20 images" # 설명: 최근 이미지 20개만 보관
      selection = {
        tagStatus   = "any"                # 태그 여부와 상관없이 모든 이미지 대상
        countType   = "imageCountMoreThan" # 개수가 기준을 넘으면
        countNumber = 20
      }
      action = { type = "expire" } # 오래된 것부터 삭제
    }]
  })
}