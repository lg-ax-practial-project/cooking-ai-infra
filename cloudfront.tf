# ===== 단계 G(웹 시연): CloudFront → 백엔드 비공개 연결 =====
# W1: VPC 오리진 - CloudFront가 VPC 안의 전용 연결로 백엔드 8080에 접근 (공개 인터넷을 거치지 않음)
resource "aws_cloudfront_vpc_origin" "backend" {
  vpc_origin_endpoint_config {
    name                   = "cooking-ai-backend"
    arn                    = aws_instance.backend.arn # 연결 대상: 백엔드 EC2
    http_port              = 8080                     # FastAPI 포트
    https_port             = 443                      # 필수 항목이라 넣음 (실제로는 HTTP만 사용)
    origin_protocol_policy = "http-only"              # 비공개 연결 구간은 HTTP (웹 시연 명세 6.1 B안)

    origin_ssl_protocols {
      items    = ["TLSv1.2"] # 필수 항목 (http-only라 실제로 쓰이지 않음)
      quantity = 1
    }
  }

}
