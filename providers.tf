provider "aws" {
  region = "ap-southeast-2"

  default_tags {
    tags = {
      Project   = "cooking-ai"
      ManagedBy = "terraform"
    }
  }
}

# ManagedBy = "terraform": 콘솔에서 이 태그를 보면 "이건 Terraform으로 만든 거니 콘솔에서 직접 고치지 말자"는 표시가 됩니다. 
# 콘솔에서 직접 고치면 Terraform 코드와 실제 상태가 어긋나는데, 이걸 드리프트(drift)라고 부릅니다.
