variable "budget_email" {
  description = "예산 알림을 받을 이메일"
  type        = string
}

variable "monthly_budget_usd" {
  description = "월 예산 한도 (USD, 크레딧 차감 전 기준)"
  type        = string
  default     = "30"
}

# default가 없는 변수(budget_email)는 반드시 값을 넣어야 합니다. 값이 없으면 plan 때 Terraform이 직접 물어봅니다.
# 한도가 string인 이유: AWS Budgets API가 금액을 문자열로 받기 때문입니다.
