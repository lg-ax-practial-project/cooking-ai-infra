#H23: SNS로 받은 CloudWatch 알람을 Teams 팀 채팅 카드로 바꿔 보낸다
import json
import os
import urllib.request


def handler(event, context):
    for record in event["Records"]:  # SNS는 메시지를 Records 목록에 담아 보낸다
        alarm = json.loads(record["Sns"]["Message"])  # 알람 내용은 JSON 문자열로 들어온다
        text = f"[{alarm['NewStateValue']}] {alarm['AlarmName']}: {alarm['NewStateReason']}"
        card = {"type": "message", "attachments": [{
            "contentType": "application/vnd.microsoft.card.adaptive", "contentUrl": None,
            "content": {"$schema": "http://adaptivecards.io/schemas/adaptive-card.json",
                        "type": "AdaptiveCard", "version": "1.2",
                        "body": [{"type": "TextBlock", "text": text, "wrap": True}]}}]}
        req = urllib.request.Request(os.environ["TEAMS_WEBHOOK"], data=json.dumps(card).encode(),
                                     headers={"Content-Type": "application/json"})
        urllib.request.urlopen(req, timeout=10).close()  # 실패하면 예외 → Lambda가 자동 재시도