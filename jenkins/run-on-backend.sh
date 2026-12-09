#!/bin/bash
# ===== 백엔드 EC2(Role=backend)에서 셸 스크립트를 SSM Run Command로 실행하고 출력을 돌려줌 =====
# 사용법: bash jenkins/run-on-backend.sh <백엔드에서 실행할 스크립트 파일>
set -euo pipefail

SCRIPT_FILE="$1"
# 명령을 base64 한 줄로 바꿈 (따옴표·줄바꿈이 JSON을 깨지 않게)
B64=$(base64 -w0 "$SCRIPT_FILE")
# 1) 명령 보내기: 태그 Role=backend 인 EC2에만 (IAM도 이 태그만 허용)
#    --timeout-seconds 60: 60초 안에 시작 못 한 명령은 아예 실행 안 됨 (늦게 도착한 배포가 롤백 뒤에 도는 것 방지)
#    mkdir -p + flock: /opt/oneshot 디렉터리가 없으면 만든 뒤 잠금 파일을 잡고 실행 → 동시 실행 방지
CMD_ID=$(aws ssm send-command \
  --region "$AWS_REGION" \
  --document-name AWS-RunShellScript \
  --targets Key=tag:Role,Values=backend \
  --timeout-seconds 60 \
  --parameters "{\"commands\":[\"mkdir -p /opt/oneshot && echo $B64 | base64 -d | flock /opt/oneshot/deploy.lock bash\"]}" \
  --query Command.CommandId --output text)

# 2) 끝날 때까지 5초 간격으로 최대 5분 대기 (조회가 일시적으로 실패해도 Unknown으로 보고 계속 기다림)
STATUS=None
for _ in $(seq 1 60); do
  STATUS=$(aws ssm list-command-invocations --region "$AWS_REGION" --command-id "$CMD_ID" \
    --query 'CommandInvocations[0].Status' --output text) || STATUS=Unknown
  case "$STATUS" in
    Pending|InProgress|Delayed|None|Unknown) sleep 5 ;;
    *) break ;;
  esac
done

# 3) 출력 꺼내기 (조회 실패 안내문은 stderr로 보내 stdout 파싱을 깨지 않으며, 성공한 배포를 실패로 만들지 않음)
aws ssm list-command-invocations --region "$AWS_REGION" --command-id "$CMD_ID" --details \
  --query 'CommandInvocations[0].CommandPlugins[0].Output' --output text || echo "(출력 조회 실패, 상태로만 판단)" >&2

if [ "$STATUS" != "Success" ]; then
  echo "백엔드 명령 실패: $STATUS (Command ID: $CMD_ID)" >&2
  exit 1
fi
