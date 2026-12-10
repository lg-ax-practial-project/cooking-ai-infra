# --------------------------------------------------------------------------------------------------------------------------------------------------
# ① 버전 고정 (required_providers)
# Terraform 본체와 AWS provider(AWS와 통신하는 플러그인)는 따로 업데이트됩니다. 버전을 정해 두지 않으면 팀장 PC나 CI에서 다른 버전이 설치돼 결과가 달라질 수 있습니다.
# 1단계에서 커밋하기로 한 .terraform.lock.hcl이 바로 이 버전을 정확히 기록하는 파일입니다.

# ② default_tags
# 개인 계정을 쓰기로 하면서 "모든 리소스에 Project=cooking-ai 태그를 붙인다"고 정했습니다. 
# provider에 한 번 적어 두면 Terraform이 만드는 모든 리소스에 자동으로 붙습니다. 리소스마다 적다가 빠뜨릴 일이 없습니다.

# ③ 프로필은 코드에 적지 않습니다
# profile = "cooking"을 코드에 넣으면, 그 프로필이 없는 GitHub Actions(8단계)나 팀장 PC에서 바로 실패합니다. 
# 그래서 프로필은 실행하는 사람이 환경 변수 AWS_PROFILE로 지정합니다. 코드에는 리전만 적습니다
# ---------------------------------------------------------------------------------------------------------------------------------------------------
terraform {
  required_version = ">=1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }
}


# required_version: Terraform 본체가 1.10 이상이어야 실행됩니다. 지금 PC는 1.17이라 통과합니다.
# source = "hashicorp/aws": 공식 Terraform Registry에 있는 AWS provider를 씁니다.
# ~> 6.0: 6.x 안에서는 최신 버전을 쓰고, 7.0으로는 자동으로 올라가지 않습니다. 메이저 버전이 바뀌면 사용법이 달라질 수 있어서 막아 두는 겁니다.
