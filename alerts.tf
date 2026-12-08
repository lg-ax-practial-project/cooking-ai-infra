# ===== H17 5단계: 백엔드 5xx 발생 시 이메일 알림 =====
# 로그 줄 → (지표 필터) 숫자 → (알람) 판단 → (SNS) 이메일

# 알림을 보낼 우편함
resource "aws_sns_topic" "backend_alerts" {
  name = "cooking-ai-backend-alerts"
}

# 우편함을 받아 볼 이메일 (주소는 terraform.tfvars에만 둔다, Git 제외)
resource "aws_sns_topic_subscription" "backend_alerts_email" {
  topic_arn = aws_sns_topic.backend_alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# 로그에서 5xx 응답 줄을 세어 숫자로 만드는 규칙
# 패턴은 PowerShell로 시험한 것과 같다: "HTTP/1.1\" 5" (uvicorn 접근 로그의 상태 코드 5xx)
resource "aws_cloudwatch_log_metric_filter" "backend_5xx" {
  name           = "cooking-ai-backend-5xx"
  log_group_name = aws_cloudwatch_log_group.backend.name
  pattern        = "\"HTTP/1.1\\\" 5\""

  metric_transformation {
    name          = "Backend5xxCount"
    namespace     = "CookingAI/Backend" # 우리가 만든 지표의 묶음 이름
    value         = "1"                 # 한 줄 찾을 때마다 1씩 더함
    default_value = "0"                 # 5xx가 없는 동안은 0으로 기록
  }
}

# 5분 동안 5xx가 1건이라도 있으면 경보 → SNS로 이메일
resource "aws_cloudwatch_metric_alarm" "backend_5xx" {
  alarm_name          = "cooking-ai-backend-5xx"
  alarm_description   = "Backend returned 5xx. Check Logs Insights on /cooking-ai/backend."
  namespace           = "CookingAI/Backend"
  metric_name         = "Backend5xxCount"
  statistic           = "Sum"
  period              = 300 # 5분 단위
  evaluation_periods  = 1   # 한 구간만 넘어도 경보
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching" # 서버가 꺼져 데이터가 없으면 정상으로 본다
  alarm_actions       = [aws_sns_topic.backend_alerts.arn]
}