# ===== 4-2 원격 state: 장부를 S3 금고에 두고, 실행 중에는 잠금 파일로 동시 실행을 막음 =====
# backend 블록에는 변수를 쓸 수 없어서 값을 직접 적음 (버킷은 bootstrap/에서 만듦)
terraform {
  backend "s3" {
    bucket       = "cooking-ai-tfstate-885838"
    key          = "cooking-ai/terraform.tfstate" # 버킷 안의 state 파일 경로
    region       = "ap-southeast-2"
    encrypt      = true # 업로드 시 서버 측 암호화 요청
    use_lockfile = true # S3 잠금 파일(.tflock) 사용, DynamoDB 불필요 (Terraform 1.10+)
  }
}