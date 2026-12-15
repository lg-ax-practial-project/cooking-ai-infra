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

# W2-1: 웹 빌드 파일 보관용 S3 (비공개 - CloudFront만 읽게 W2-2에서 허용)
resource "aws_s3_bucket" "web" {
  bucket_prefix = "cooking-ai-web-" # 전 세계 고유 이름이 필요해 뒤에 무작위 문자를 자동으로 붙임
  force_destroy = true
}

# 퍼블릭 액세스 4가지 모두 차단 (실수로 공개되는 것 방지)
resource "aws_s3_bucket_public_access_block" "web" {
  bucket                  = aws_s3_bucket.web.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ----- W2-2: CloudFront 배포 (HTTPS 주소 하나에 웹 화면 + API) -----

# AWS 관리형 정책 (이름으로 조회)
data "aws_cloudfront_cache_policy" "optimized" { name = "Managed-CachingOptimized" } # 화면 파일: 캐시
data "aws_cloudfront_cache_policy" "disabled" { name = "Managed-CachingDisabled" }   # API: 캐시 안 함
data "aws_cloudfront_origin_request_policy" "all_viewer" {
  name = "Managed-AllViewerAndCloudFrontHeaders-2022-06" # Authorization·접속자 IP 헤더까지 백엔드로 전달
}

data "aws_cloudfront_response_headers_policy" "security" {
  name = "Managed-SecurityHeadersPolicy" # HSTS·nosniff·X-Frame-Options 등 보안 헤더
}

# OAC: CloudFront가 비공개 S3를 읽을 때 쓰는 서명 열쇠
resource "aws_cloudfront_origin_access_control" "web" {
  name                              = "cooking-ai-web"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# 화면 경로(/share?url=... 등 확장자 없는 주소를) index.html로 바꿔 Flutter 앱이 열리게 함 (PWA 공유 수신)
# 오류 응답 설정 대신 함수를 쓰는 이유: API(/v1)의 404·403까지 index.html로 바뀌는 것을 막기 위해
resource "aws_cloudfront_function" "spa" {
  name    = "cooking-ai-spa-rewrite"
  runtime = "cloudfront-js-2.0"
  publish = true
  code    = <<-EOT
    function handler(event) {
      var r = event.request;
      if (!r.uri.includes('.')) { r.uri = '/index.html'; }
      return r;
    }
  EOT
}

resource "aws_cloudfront_distribution" "web" {
  enabled             = true
  comment             = "cooking-ai web demo (QR)"
  default_root_object = "index.html"
  price_class         = "PriceClass_200" # 한국 포함 지역, 가장 비싼 일부 지역 제외

  # 오리진 1: 웹 화면 (S3, OAC)
  origin {
    origin_id                = "s3-web"
    domain_name              = aws_s3_bucket.web.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.web.id
  }

  # 오리진 2: 백엔드 API (W1 VPC 오리진, 비공개 연결)
  origin {
    origin_id   = "backend"
    domain_name = aws_instance.backend.private_dns # VPC 오리진은 EC2의 사설 DNS 이름을 씀
    vpc_origin_config {
      vpc_origin_id = aws_cloudfront_vpc_origin.backend.id
    }
  }

  # 기본: 웹 화면 (캐쉬 0, HTTP로 오면 HTTPS로 이동)
  default_cache_behavior {
    target_origin_id           = "s3-web"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD"]
    cached_methods             = ["GET", "HEAD"]
    cache_policy_id            = data.aws_cloudfront_cache_policy.optimized.id
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.security.id
    compress                   = true

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.spa.arn
    }
  }

  # /v1/*: 백엔드 API (캐시 X, 모든 메서드, 헤더·본문 그대로 전달)
  ordered_cache_behavior {
    path_pattern               = "/v1/*"
    target_origin_id           = "backend"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods             = ["GET", "HEAD"]
    cache_policy_id            = data.aws_cloudfront_cache_policy.disabled.id
    origin_request_policy_id   = data.aws_cloudfront_origin_request_policy.all_viewer.id
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.security.id
  }

  restrictions {
    geo_restriction { restriction_type = "none" }
  }

  # 도메인 없이 *.cloudfront.net 기본 인증서로 HTTPS
  viewer_certificate {
    cloudfront_default_certificate = true
  }
}

# 버킷 정책: 이 CloudFront 배포만 S3 파일 읽기 허용
resource "aws_s3_bucket_policy" "web" {
  bucket = aws_s3_bucket.web.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowCloudFrontRead"
      Effect    = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action    = "s3:GetObject"
      Resource  = "${aws_s3_bucket.web.arn}/*"
      Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.web.arn } }
    }]
  })
}

# 만들어진 HTTPS 주소 (QR 코드에 넣을 주소)
output "web_url" {
  value = "https://${aws_cloudfront_distribution.web.domain_name}"
}

# ----- W2-3: 백엔드 8080을 CloudFront VPC 오리진에서만 추가 허용 -----
# AWS가 W1에서 자동으로 만든 전용 보안 그룹을 이름으로 찾음 (Terraform이 만든 것이 아님)
data "aws_security_group" "cloudfront_vpc_origin" {
  name       = "CloudFront-VPCOrigins-Service-SG"
  vpc_id     = aws_vpc.main.id
  depends_on = [aws_cloudfront_vpc_origin.backend]
}

resource "aws_vpc_security_group_ingress_rule" "backend_from_cloudfront" {
  security_group_id = aws_security_group.backend.id
  # 설명: CloudFront 비공개 연결에서 오는 API 요청
  description                  = "CloudFront VPC origin to API"
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
  referenced_security_group_id = data.aws_security_group.cloudfront_vpc_origin.id # IP가 아니라 이 보안 그룹에서 오는 연결만
}

# W5-2: 웹 배포 워크플로가 쓸 값 (GitHub Variables에 등록, 비밀값 아님)
output "web_bucket_name" {
  value = aws_s3_bucket.web.id
}

output "web_distribution_id" {
  value = aws_cloudfront_distribution.web.id
}
