#!/bin/bash
# ===== H4: 배포 결과를 GitHub에 표시 (모노레포 커밋 옆 deploy/dev 상태, 롤백까지 실패하면 이슈) =====
# 사용: github-report.sh <success|failure|error> <설명(영어)> [issue]
# 토큰(GH_TOKEN)은 Jenkins 자격 증명에서 환경 변수로만 받는다 (파일·로그에 남기지 않음)
set -euo pipefail
: "${GH_TOKEN:?}" "${NEW_TAG:?}" # 값이 없으면 즉시 중단

REPO=lg-ax-practial-project/one-shot-one-cook
api() { # GitHub REST API에 POST (실패하면 curl이 0이 아닌 값으로 끝남)
  curl -fsS --max-time 20 -X POST "https://api.github.com/repos/$REPO/$1" \
    -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" \
    -d "$2" > /dev/null
}

# 두 요청은 서로 독립: 상태 표시가 실패해도 긴급 이슈는 반드시 시도 (set -e로 중간에 끝나지 않게 || 로 받음)
rc=0

# 1) 이미지와 같은 커밋(NEW_TAG = 커밋 SHA)에 배포 결과 표시
api "statuses/$NEW_TAG" "{\"state\":\"$1\",\"context\":\"deploy/dev\",\"description\":\"$2\"}" || rc=1

# 2) 롤백까지 실패했을 때만 이슈로 팀에 기록
if [ "${3:-}" = issue ]; then
  api issues "{\"title\":\"URGENT: dev rollback failed ($NEW_TAG)\",\"body\":\"Deploy of $NEW_TAG failed and the automatic rollback also failed. The dev server may be down. The infra owner must check Jenkins.\"}" || rc=1
fi

exit $rc # 하나라도 실패했으면 Jenkins가 UNSTABLE로 표시
