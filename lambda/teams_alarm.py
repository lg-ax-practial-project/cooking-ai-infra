#H23: SNS로 받은 CloudWatch 알람을 Teams 팀 채팅 카드로 바꿔 보낸다
import json
import os
import re
import urllib.request
from datetime import datetime, timedelta

# 알람 이름 → 사람이 읽는 제목·확인 방법 (없는 알람은 AWS 원문으로 보냄)
GUIDE = {
    "cooking-ai-backend-5xx": ("🚨 백엔드 서버 오류(5xx) 발생",
                               "CloudWatch → Logs Insights → `/cooking-ai/backend`에서 `HTTP/1.1\" 5` 검색"),
}


def message(alarm):
    raw = f"[{alarm['NewStateValue']}] {alarm['AlarmName']}: {alarm['NewStateReason']}"
    guide = GUIDE.get(alarm["AlarmName"])
    # 원문 예: "... 1 datapoint [3.0 (15/12/26 06:25:00)] was greater than ..." (구간 시작, UTC)
    m = re.search(r"\[([\d.]+) \((\d\d/\d\d/\d\d \d\d:\d\d:\d\d)\)", alarm["NewStateReason"])
    if alarm["NewStateValue"] != "ALARM" or not guide or not m:
        return raw  # 예상과 다른 형식이면 원문 그대로 (알림이 빠지는 것보다 낫다)
    start = datetime.strptime(m.group(2), "%d/%m/%y %H:%M:%S") + timedelta(hours=9)  # UTC → KST
    end = start + timedelta(seconds=alarm["Trigger"]["Period"])
    return "\n\n".join([
        f"**{guide[0]}**",
        f"- 언제: {start:%m/%d %H:%M}~{end:%H:%M} (KST, {alarm['Trigger']['Period'] // 60}분 구간)",
        f"- 몇 건: {float(m.group(1)):g}건 (이 구간만, 기준 {alarm['Trigger']['Threshold']:g}건 이상. 이후 오류는 알람이 풀릴 때까지 다시 안 알림)",
        f"- 확인: {guide[1]}",
        f"원문: {raw}",
    ])


def handler(event, context):
    for record in event["Records"]:  # SNS는 메시지를 Records 목록에 담아 보낸다
        alarm = json.loads(record["Sns"]["Message"])  # 알람 내용은 JSON 문자열로 들어온다
        card = {"type": "message", "attachments": [{
            "contentType": "application/vnd.microsoft.card.adaptive", "contentUrl": None,
            "content": {"$schema": "http://adaptivecards.io/schemas/adaptive-card.json",
                        "type": "AdaptiveCard", "version": "1.2",
                        "body": [{"type": "TextBlock", "text": message(alarm), "wrap": True}]}}]}
        req = urllib.request.Request(os.environ["TEAMS_WEBHOOK"], data=json.dumps(card).encode(),
                                     headers={"Content-Type": "application/json"})
        urllib.request.urlopen(req, timeout=10).close()  # 실패하면 예외 → Lambda가 자동 재시도
