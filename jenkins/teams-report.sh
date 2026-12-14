#!/bin/bash
# ===== H23: 배포 결과를 Teams 팀 채팅으로 알림 (한글, 커밋 작성자 표시) =====
# 사용: teams-report.sh <success|failure|error> <설명(영어, GitHub 상태와 같은 문구)>
# 웹훅 URL(TEAMS_WEBHOOK)은 Jenkins 자격 증명에서 환경 변수로만 받는다 (파일·로그에 남기지 않음)
set -euo pipefail
: "${TEAMS_WEBHOOK:?}" "${NEW_TAG:?}" # 값이 없으면 즉시 중단
REPO=lg-ax-practial-project/one-shot-one-cook

# 커밋 작성자·제목: 공개 저장소라 토큰 없이 조회(시간당 60회 한도, 배포 횟수보다 충분). 실패해도 알림은 보냄
COMMIT=$(mktemp)
trap 'rm -f "$COMMIT"' EXIT
curl -fsS --max-time 10 "https://api.github.com/repos/$REPO/commits/$NEW_TAG" -o "$COMMIT" 2>/dev/null || echo '{}' > "$COMMIT"

# JSON은 python으로 만들어 커밋 제목의 따옴표·한글이 카드를 깨지 않게 함
STATE="$1" DETAIL="$2" COMMIT_FILE="$COMMIT" REPO="$REPO" python3 - <<'PY' |
import json, os, re
names = {"HBy-cloud": "한부용", "Ahnjiseong": "안지성", "alsdldhkdwk3-commits": "김민",
         "ahyun0530": "김아현", "j-wonee": "김주원"}  # 모노레포 notify-failure.yml과 같은 목록
try:
    c = json.load(open(os.environ["COMMIT_FILE"], encoding="utf-8"))
except ValueError:
    c = {}
login = (c.get("author") or {}).get("login") or ""
title = ((c.get("commit") or {}).get("message") or "").split("\n")[0]
state, detail, sha = os.environ["STATE"], os.environ["DETAIL"], os.environ["NEW_TAG"]
blocked = re.match(r"Blocked: (\d+)", detail)
if blocked:
    status = f"차단 (이미지에 심각 취약점 {blocked.group(1)}건, 배포 안 함)"
else:
    status = {"success": "성공", "failure": "실패 → 이전 버전으로 롤백",
              "error": "배포·롤백 모두 실패 (서버 확인 필요)"}.get(state, state)
    scan = re.search(r"\(scan unavailable: ([\w-]+)\)", detail)
    if scan:
        status += f" (취약점 검사 결과 없음: {scan.group(1)})"
author = f"{names.get(login, login)}({login})" if login in names else (login or "작성자 확인 불가")
text = f"[백엔드 dev 배포] {status} · {author}" + (f": {title}" if title else "") + f" ({sha[:7]}) [커밋 보기](https://github.com/{os.environ['REPO']}/commit/{sha})"
card = {"$schema": "http://adaptivecards.io/schemas/adaptive-card.json", "type": "AdaptiveCard",
        "version": "1.2", "body": [{"type": "TextBlock", "text": text, "wrap": True}]}
# Teams 워크플로가 받는 형식: type=message + Adaptive Card 첨부 1개
print(json.dumps({"type": "message", "attachments": [{"contentType": "application/vnd.microsoft.card.adaptive",
                  "contentUrl": None, "content": card}]}, ensure_ascii=False))
PY
  curl -fsS --max-time 20 -X POST "$TEAMS_WEBHOOK" -H "Content-Type: application/json; charset=utf-8" -d @- > /dev/null
