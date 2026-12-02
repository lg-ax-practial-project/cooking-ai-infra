# ===== 4-1 부트스트랩: 본 설정의 state를 보관할 S3 버킷만 만든다 =====
# 이 폴더의 state는 로컬에 둔다 (버킷 하나뿐이라 잃어도 import로 복구 가능)
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "ap-southeast-2"

  default_tags {
    tags = {
      Project   = "cooking-ai"
      ManagedBy = "terraform"
    }
  }
}

# state 금고. 이름은 전 세계에서 유일해야 해서 임의 숫자를 붙임 (계정 번호는 공개 저장소라 사용 안 함)
resource "aws_s3_bucket" "tfstate" {
  bucket = "cooking-ai-tfstate-885838"

  # 실수로 destroy해도 Terraform이 멈춤 (state를 잃으면 모든 리소스 관리가 끊김)
  lifecycle {
    prevent_destroy = true
  }
}

# 버전 관리: state를 덮어써도 이전 버전이 남아 되돌릴 수 있음
resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  versioning_configuration {
    status = "Enabled"
  }
}

# 저장 시 암호화 (S3 관리 키, 추가 비용 없음)
resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# 퍼블릭 접근 4가지 모두 차단 (state에는 리소스 ID 등 민감한 정보가 들어감)
resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket                  = aws_s3_bucket.tfstate.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
