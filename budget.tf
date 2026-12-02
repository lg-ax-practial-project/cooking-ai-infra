resource "aws_budgets_budget" "monthly" {
  name         = "cooking-ai-monthly"
  budget_type  = "COST"
  limit_amount = var.monthly_budget_usd
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_types {             # 가장 중요한 설정
    include_credit = false # 기본 설정에서는 비용에서 크레딧이 먼저 차감. 이후 실제 비용이 계속 $0으로 계산돼서 알림이 영원히 오지 않는다.
  }                        # 크레딧을 빼고 계산해야 "크레딧이 얼마나 빨리 줄고 있는지"를 볼 수 있다.

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL" # 실제로 쓴 돈이 기준을 넘었을 때
    subscriber_email_addresses = [var.budget_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED" # 지금 속도로 가면 월말에 예산 기준을 넘을 것으로 예측될 때. 미리 경고
    subscriber_email_addresses = [var.budget_email]
  }
}

# resource "종류" "이름": 종류는 AWS 리소스 유형이고, 이름(monthly)은 Terraform 코드 안에서만 쓰는 별명입니다.
# var.이름: variables.tf에 선언한 변수를 가져다 씁니다.
# 알림 두 개의 뜻: 이번 달 실제 사용이 $30(60의 50%)를 넘으면 메일, 월말에 $60을 넘을 것으로 예측되면 메일.
