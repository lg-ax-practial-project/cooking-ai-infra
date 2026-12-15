# ===== H23 4단계: 5xx 알람을 Teams 팀 채팅으로 (SNS → Lambda → 웹훅) =====

# lambda/ 폴더의 파이썬 파일을 zip으로 묶음 (내용이 바뀌면 해시가 달라져 Lambda가 갱신됨)
data "archive_file" "teams_alarm" {
  type        = "zip"
  source_file = "${path.module}/lambda/teams_alarm.py"
  output_path = "${path.module}/.build/teams_alarm.zip"
}

# Lambda 실행 기록 (보관 7일)
resource "aws_cloudwatch_log_group" "teams_alarm" {
  name              = "/aws/lambda/cooking-ai-teams-alarm"
  retention_in_days = 7
}

# Lambda가 쓸 역할: Lambda 서비스만 이 역할을 맡을 수 있음
resource "aws_iam_role" "teams_alarm" {
  name = "cooking-ai-teams-alarm"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# 권한: 자기 로그 그룹에 로그 쓰기만 (최소 권한)
resource "aws_iam_role_policy" "teams_alarm_logs" {
  name = "write-own-logs"
  role = aws_iam_role.teams_alarm.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "${aws_cloudwatch_log_group.teams_alarm.arn}:*"
    }]
  })
}

# 권한: 5xx 카드에 오류 경로·코드를 넣으려고 백엔드 로그 그룹 하나만 검색 (읽기 전용)
resource "aws_iam_role_policy" "teams_alarm_read_backend" {
  name = "read-backend-logs"
  role = aws_iam_role.teams_alarm.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:FilterLogEvents"]
      Resource = [aws_cloudwatch_log_group.backend.arn, "${aws_cloudwatch_log_group.backend.arn}:*"]
    }]
  })
}

resource "aws_lambda_function" "teams_alarm" {
  function_name    = "cooking-ai-teams-alarm"
  role             = aws_iam_role.teams_alarm.arn
  runtime          = "python3.13"
  handler          = "teams_alarm.handler" # 파일명.함수명
  filename         = data.archive_file.teams_alarm.output_path
  source_code_hash = data.archive_file.teams_alarm.output_base64sha256
  timeout          = 15
  environment {
    variables = {
      TEAMS_WEBHOOK = var.teams_webhook_url
      LOG_GROUP     = aws_cloudwatch_log_group.backend.name # 5xx 카드에 오류 경로·코드 표시용
    }
  }
  # 로그 그룹·권한이 먼저 있어야 첫 실행 로그가 7일 보관 그룹에 남음
  depends_on = [aws_cloudwatch_log_group.teams_alarm, aws_iam_role_policy.teams_alarm_logs, aws_iam_role_policy.teams_alarm_read_backend]
}

# 기존 알림 토픽에 Lambda를 구독자로 추가 (이메일 구독은 그대로)
resource "aws_sns_topic_subscription" "backend_alerts_teams" {
  topic_arn = aws_sns_topic.backend_alerts.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.teams_alarm.arn
}

# 이 SNS 토픽만 Lambda를 호출할 수 있게 허용
resource "aws_lambda_permission" "teams_alarm_sns" {
  statement_id  = "AllowBackendAlertsTopic"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.teams_alarm.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.backend_alerts.arn
}