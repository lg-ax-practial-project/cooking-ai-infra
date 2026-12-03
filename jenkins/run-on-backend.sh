#!/bin/bash
# ===== 백엔드 EC2(Role=backend)에서 셸 스크립트를 SSM Run Command로 실행하고 출력을 돌려줌 =====
# 사용법: bash jenkins/run-on-backend.sh <백엔드에서 실행할 스크립트 파일>
set -euo pipefail

SCRIPT_FILE="$1"
# 명령을 base64 한 줄로 바꿈 (따옴표·줄바꿈이 JSON을 깨지 않게)
B64=$(base64 -w0 "$SCRIPT_FILE")
# 1) 명령 보내기: 태그 Role=backend 인 EC2에만 (IAM도 이 태그만 허용)
CMD_ID=$(aws ssm send-command \
  --region "$AWS_REGION" \
  --document-name AWS-RunShellScript \
  --targets Key=tag:Role,Values=backend \
  --parameters "{\"commands\":[\"echo $B64 | base64 -d | bash\"]}" \
  --query Command.CommandId --output text)

# 2) 끝날 때까지 5초 간격으로 최대 5분 대기
STATUS=None
for _ in $(seq 1 60); do
  STATUS=$(aws ssm list-command-invocations --region "$AWS_REGION" --command-id "$CMD_ID" \
    --query 'CommandInvocations[0].Status' --output text)
  case "$STATUS" in
    Pending|InProgress|Delayed|None) sleep 5 ;;
    *) break ;;
  esac
done

# 3) 출력 꺼내기 (실패해도 원인 확인용으로 먼저 출력)
aws ssm list-command-invocations --region "$AWS_REGION" --command-id "$CMD_ID" --details \
  --query 'CommandInvocations[0].CommandPlugins[0].Output' --output text

if [ "$STATUS" != "Success" ]; then
  echo "백엔드 명령 실패: $STATUS (Command ID: $CMD_ID)" >&2
  exit 1
fi
