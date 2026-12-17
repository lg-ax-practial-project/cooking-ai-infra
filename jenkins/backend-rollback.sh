#!/bin/bash
# ===== 22단계: 백엔드 EC2 안에서 실행되는 롤백 스크립트 (배포 실패 시 Jenkins가 SSM Run Command로 보냄, root로 실행) =====
# Jenkins가 맨 앞에 FAILED_DIGEST(실패한 이미지의 sha256:...) 한 줄을 붙여서 보낸다.
set -euo pipefail
: "${FAILED_DIGEST:?}" # 값이 없으면 즉시 중단

export HOME=/root
REGION=ap-southeast-2
REPO=cooking-ai-backend
STATE_DIR=/opt/oneshot
read_state() { if [ -f "$STATE_DIR/$1" ]; then cat "$STATE_DIR/$1"; else echo none; fi; }

# 1) 되돌릴 대상 고르기
#    - current가 실패 이미지다 = compose up은 통과했지만 Verify에서 실패 → 그 직전(previous)으로
#    - current가 아직 이전 이미지다 = compose up 도중 실패(컨테이너 일부가 바뀌었을 수 있음) → current를 다시 띄움
if [ "$(read_state current-digest)" = "$FAILED_DIGEST" ]; then
  TARGET_DIGEST=$(read_state previous-digest)
  TARGET_TAG=$(read_state previous-tag)
else
  TARGET_DIGEST=$(read_state current-digest)
  TARGET_TAG=$(read_state current-tag)
fi
echo "$FAILED_DIGEST" > "$STATE_DIR/failed-digest" # Jenkins Detect가 같은 실패 이미지를 2분마다 다시 배포하지 않게 기록
if [ "$TARGET_DIGEST" = none ] || [ ! -d "$STATE_DIR/releases/$TARGET_TAG" ]; then
  echo "롤백 대상 없음 (target: $TARGET_TAG): 수동 확인 필요" >&2
  exit 1
fi
echo "롤백 대상: $TARGET_TAG ($TARGET_DIGEST)"

# 2) 배포 때와 같은 방식으로 기동 (compose 파일은 배포 때 releases/<커밋>에 받아 둔 것을 그대로 사용)
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="$ACCOUNT.dkr.ecr.$REGION.amazonaws.com"
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "$REGISTRY"
DEMO_TOKEN_01=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/DEMO_TOKEN_01 --with-decryption --query Parameter.Value --output text)
DEMO_TOKEN_02=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/DEMO_TOKEN_02 --with-decryption --query Parameter.Value --output text)
# 학원 PostgreSQL 접속 주소 (API 카탈로그 조회용, TS-029)
DATABASE_URL=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/DATABASE_URL --with-decryption --query Parameter.Value --output text)
# Gemini 사진 인식 키 (H12, 워커가 사용)
GEMINI_API_KEY=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/GEMINI_API_KEY --with-decryption --query Parameter.Value --output text)
# 유튜브 참고 영상 검색 키 (H15, API가 사용)
YOUTUBE_API_KEY=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/YOUTUBE_API_KEY --with-decryption --query Parameter.Value --output text)
# OpenAI 사진 인식·조리 질문 키 (H18, API·워커가 사용)
OPENAI_API_KEY=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/OPENAI_API_KEY --with-decryption --query Parameter.Value --output text)
# 구글 웹 로그인 (#173): 클라이언트 ID(공개값)와 앱 JWT 서명 키(API가 사용)
# 카카오 웹 로그인 (#179): REST 키·시크릿(API만 사용), 콜백 주소(공개값)
GOOGLE_CLIENT_ID=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/GOOGLE_CLIENT_ID --with-decryption --query Parameter.Value --output text)
APP_JWT_SECRET=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/APP_JWT_SECRET --with-decryption --query Parameter.Value --output text)
KAKAO_REST_API_KEY=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/KAKAO_REST_API_KEY --with-decryption --query Parameter.Value --output text)
KAKAO_CLIENT_SECRET=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/KAKAO_CLIENT_SECRET --with-decryption --query Parameter.Value --output text)
KAKAO_REDIRECT_URI=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/KAKAO_REDIRECT_URI --query Parameter.Value --output text)
THINQ_PAT=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/THINQ_PAT --with-decryption --query Parameter.Value --output text)
THINQ_CLIENT_ID=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/THINQ_CLIENT_ID --with-decryption --query Parameter.Value --output text)
THINQ_API_KEY=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/THINQ_API_KEY --with-decryption --query Parameter.Value --output text)
THINQ_LOGIN_SYNC_ENABLED=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/THINQ_LOGIN_SYNC_ENABLED --query Parameter.Value --output text)
GOOGLE_CLIENT_SECRET=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/GOOGLE_CLIENT_SECRET --with-decryption --query Parameter.Value --output text)
GOOGLE_REDIRECT_URI=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/GOOGLE_REDIRECT_URI --query Parameter.Value --output text)
# 웹 레시피 검색 키 (REVIEW-R01)
TAVILY_API_KEY=$(aws ssm get-parameter --region "$REGION" --name /cooking-ai/backend/TAVILY_API_KEY --with-decryption --query Parameter.Value --output text)
export DEMO_TOKEN_01 DEMO_TOKEN_02 DATABASE_URL GEMINI_API_KEY YOUTUBE_API_KEY OPENAI_API_KEY GOOGLE_CLIENT_ID APP_JWT_SECRET KAKAO_REST_API_KEY KAKAO_CLIENT_SECRET KAKAO_REDIRECT_URI GOOGLE_CLIENT_SECRET GOOGLE_REDIRECT_URI THINQ_PAT THINQ_CLIENT_ID THINQ_API_KEY THINQ_LOGIN_SYNC_ENABLED TAVILY_API_KEY
export BACKEND_IMAGE="$REGISTRY/$REPO@$TARGET_DIGEST"
cd "$STATE_DIR/releases/$TARGET_TAG"
docker compose -f compose.yaml -f compose.ec2.yaml up -d --no-build --wait --wait-timeout 180

# 3) 배포 기록을 되돌린 버전으로 맞춤 (previous는 그대로 둠: 한 단계 이전까지만 롤백)
echo "$TARGET_DIGEST" > "$STATE_DIR/current-digest"
echo "$TARGET_TAG" > "$STATE_DIR/current-tag"
echo "롤백 완료: $TARGET_TAG ($TARGET_DIGEST), 실패 이미지 기록: $FAILED_DIGEST"
