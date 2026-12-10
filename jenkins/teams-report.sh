#!/bin/bash
# ===== H23: 배포 결과를 Teams 팀 채팅으로 알림 =====
# 사용: teams-report.sh <success|failure|error> <설명(영어)>
# 웹훅 URL(TEAMS_WEBHOOK)은 Jenkins 자격 증명에서 환경 변수로만 받는다 (파일·로그에 남기지 않음)
set -euo pipefail
: "${TEAMS_WEBHOOK:?}" "${NEW_TAG:?}" # 값이 없으면 즉시 중단

TEXT="[dev deploy] $1: $2 (commit ${NEW_TAG:0:7})"

# Teams 워크플로가 받는 형식: type=message + Adaptive Card 첨부 1개
curl -fsS --max-time 20 -X POST "$TEAMS_WEBHOOK" -H "Content-Type: application/json" -d @- > /dev/null <<EOF
{"type":"message","attachments":[{"contentType":"application/vnd.microsoft.card.adaptive","contentUrl":null,
"content":{"\$schema":"http://adaptivecards.io/schemas/adaptive-card.json","type":"AdaptiveCard","version":"1.2",
"body":[{"type":"TextBlock","text":"$TEXT","wrap":true}]}}]}
EOF
