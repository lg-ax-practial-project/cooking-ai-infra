# H14: 시연·발표 중 실시간으로 보는 CloudWatch 대시보드 (알람이 아니라 보는 화면)
# 대시보드는 리전에 속하지 않으므로, 위젯마다 지표가 있는 리전을 따로 지정한다
# 비용: 사용자 지정 대시보드 3개·각 지표 50개까지 무료 (이 대시보드는 지표 7개)
resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "cooking-ai-dev"

  dashboard_body = jsonencode({
    start = "-PT3H" # 대시보드를 열면 최근 3시간을 보여 줌
    widgets = [
      # ① CloudFront 요청 수: CloudFront 지표는 버지니아(us-east-1)에만 쌓인다
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6
        properties = {
          title    = "CloudFront 요청수"
          region   = "us-east-1"
          stat     = "Sum"
          period   = 300
          view     = "timeSeries"
          timezone = "+0900" # 그래프 시각을 한국 시간(UTC+9)으로 표시
          metrics = [
            ["AWS/CloudFront", "Requests", "DistributionId", aws_cloudfront_distribution.web.id, "Region", "Global"]
          ]
        }
      },
      # ② CloudFront 오류율(%): 5xx는 서버 문제, 4xx는 주로 잘못된 요청
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 6
        properties = {
          title    = "CloudFront 오류율 (%)"
          region   = "us-east-1"
          stat     = "Average"
          period   = 300
          view     = "timeSeries"
          timezone = "+0900" # 그래프 시각을 한국 시간(UTC+9)으로 표시
          metrics = [
            ["AWS/CloudFront", "4xxErrorRate", "DistributionId", aws_cloudfront_distribution.web.id, "Region", "Global"],
            ["AWS/CloudFront", "5xxErrorRate", "DistributionId", aws_cloudfront_distribution.web.id, "Region", "Global"]
          ]
        }
      },
      # ③ EC2 CPU 사용률(%): 기본 모니터링이라 5분 간격(무료)
      {
        type   = "metric"
        x      = 0
        y      = 6
        width  = 12
        height = 6
        properties = {
          title    = "EC2 CPU 사용율(%)"
          region   = "ap-southeast-2"
          stat     = "Average"
          period   = 300
          view     = "timeSeries"
          timezone = "+0900" # 그래프 시각을 한국 시간(UTC+9)으로 표시
          metrics = [
            ["AWS/EC2", "CPUUtilization", "InstanceId", aws_instance.backend.id, { label = "backend" }],
            ["AWS/EC2", "CPUUtilization", "InstanceId", aws_instance.jenkins.id, { label = "jenkins" }]
          ]
        }
      },
      # ④ 백엔드 네트워크(바이트): 사진 업로드 등 트래픽 확인
      {
        type   = "metric"
        x      = 12
        y      = 6
        width  = 12
        height = 6
        properties = {
          title    = "백엔드 네트워크 (바이트)"
          region   = "ap-southeast-2"
          stat     = "Sum"
          period   = 300
          view     = "timeSeries"
          timezone = "+0900" # 그래프 시각을 한국 시간(UTC+9)으로 표시
          metrics = [
            ["AWS/EC2", "NetworkIn", "InstanceId", aws_instance.backend.id],
            ["AWS/EC2", "NetworkOut", "InstanceId", aws_instance.backend.id]
          ]
        }
      }
    ]
  })
}