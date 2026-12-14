variable "budget_email" {
  description = "예산 알림을 받을 이메일"
  type        = string
}

variable "monthly_budget_usd" {
  description = "월 예산 한도 (USD, 크레딧 차감 전 기준)"
  type        = string
  default     = "60"
}

# default가 없는 변수(budget_email)는 반드시 값을 넣어야 합니다. 값이 없으면 plan 때 Terraform이 직접 물어봅니다.
# 한도가 string인 이유: AWS Budgets API가 금액을 문자열로 받기 때문입니다.

# variable "backend_allowed_cidrs" {
#   description = "백엔드 8080 접속 허용 IP 대역 목록 (개발: 팀 IP /32, 시연 날만 0.0.0.0/0)"
#   type        = list(string) # 문자열 여러 개를 담는 목록

#   # plan 단계에서 입력값 검사: 비어 있거나 CIDR 형식이 아니면( 예: /32 빠뜨림 ) 바로 오류
#   validation {
#     condition = length(var.backend_allowed_cidrs) > 0 && alltrue([for c in var.backend_allowed_cidrs :
#     can(cidrhost(c, 0))])
#     error_message = "CIDR 형식 ( 예: 203.0.113.10/32)으로 1개 이상 넣어야 합니다."
#   }
# }
# condition 줄 읽는 법
# - length(...) > 0: 목록에 IP가 1개 이상 있어야 합니다.
# - for c in ... : can(cidrhost(c, 0)): 목록의 IP를 하나씩 꺼내 CIDR 형식으로 해석되는지 검사합니다.
# - alltrue([...]): 그 검사 결과가 모두 통과여야 합니다.

# 5xx 알림을 받을 이메일 (값은 terraform.tfvars에만, Git에 올리지 않음)
variable "alert_email" {
  description = "Email address for backend 5xx alerts"
  type        = string
}

variable "teams_webhook_url" {
  description = "Teams team chat workflow webhook URL for alarm notifications"
  type        = string
  sensitive   = true
}