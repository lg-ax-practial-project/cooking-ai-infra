#!/bin/bash
# ===== 백엔드 EC2 안에서 실행되는 배포 스크립트 (Jenkins가 SSM Run Command로 보냄, root로 실행) =====
# Jenkins가 맨 앞에 NEW_DIGEST(sha256:...)와 NEW_TAG(커밋 SHA) 두 줄을 붙여서 보낸다.
set -euo pipefail
: "${NEW_DIGEST:?}" "${NEW_TAG:?}" # 두 값이 없으면 즉시 중단

export HOME=/root # SSM 실행 환경에는 HOME이 없을 수 있음 (docker login 설정 파일 위치)
REGION=ap-southeast-2
REPO=cooking-ai-backend
STATE_DIR=/opt/oneshot                # 배포 기록(current·previous)과 커밋별 compose 파일 보관
APP_DIR="$STATE_DIR/releases/$NEW_TAG" # 커밋마다 폴더를 나눠 롤백 때 그 커밋의 compose 파일을 그대로 다시 씀
RAW=https://raw.githubusercontent.com/lg-ax-practial-project/one-shot-one-cook

# 1) ECR 주소: 계정 번호를 코드에 적지 않고 서버 역할로 조회 (sts 조회는 별도 권한 불필요)
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="$ACCOUNT.dkr.ecr.$REGION.amazonaws.com"
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "$REGISTRY"

# 2) 이미지와 같은 커밋의 compose 파일 2개 내려받기 (코드와 실행 설정의 버전을 일치시킴)
mkdir -p "$APP_DIR"
curl -fsSL -o "$APP_DIR/compose.yaml" "$RAW/$NEW_TAG/backend/compose.yaml"
curl -fsSL -o "$APP_DIR/compose.ec2.yaml" "$RAW/$NEW_TAG/backend/compose.ec2.yaml"

# 3) 데모 토큰을 SSM에서 꺼내 환경 변수로만 전달 (화면·파일에 남기지 않음)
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
export BACKEND_IMAGE="$REGISTRY/$REPO@$NEW_DIGEST" # 태그가 아닌 digest로 고정

# 4) 기동: 빌드 없이 이미지만 받아 실행하고, 상태 확인(/ready 포함)이 통과할 때까지 최대 3분 대기
cd "$APP_DIR"
docker compose -f compose.yaml -f compose.ec2.yaml up -d --no-build --wait --wait-timeout 180

# 5) 배포 기록 갱신: 지금 것을 previous로 옮기고 새 값을 current로 (22단계 롤백이 previous를 씀)
if [ -f "$STATE_DIR/current-digest" ]; then
  cp "$STATE_DIR/current-digest" "$STATE_DIR/previous-digest"
  cp "$STATE_DIR/current-tag" "$STATE_DIR/previous-tag"
fi
echo "$NEW_DIGEST" > "$STATE_DIR/current-digest"
echo "$NEW_TAG" > "$STATE_DIR/current-tag"
echo "배포 완료: $NEW_TAG ($NEW_DIGEST)"

# 6) 디스크 정리: 실행 중인 컨테이너가 안 쓰는 이미지 삭제 (롤백 때는 pull_policy: always로 ECR에서 다시 받음, ECR은 최근 20개 보관)
#    정리가 실패해도 배포는 이미 성공이므로 Jenkins를 실패시키지 않음
docker image prune -af | tail -1 || echo "이미지 정리 실패(배포는 성공)" >&2
