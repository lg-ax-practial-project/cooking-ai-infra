#H23: SNS로 받은 CloudWatch 알람을 Teams 팀 채팅 카드로 바꿔 보낸다
import json
import os
import re
import time
import urllib.request
from collections import Counter
from datetime import datetime, timedelta, timezone

import boto3  # Lambda 런타임에 기본 포함
from botocore.config import Config

# 알람 이름 → 사람이 읽는 제목·확인 방법 (없는 알람은 AWS 원문으로 보냄)
GUIDE = {
    "cooking-ai-backend-5xx": ("🚨 백엔드 서버 오류(5xx) 발생",
                               "CloudWatch → Logs Insights → `/cooking-ai/backend`에서 `HTTP/1.1\" 5` 검색"),
}
KST = timezone(timedelta(hours=9))
LOOKUP_SECONDS = 4  # 로그 조회 전체 한도: 4초 + 마지막 호출 5초 + 웹훅 5초 < Lambda 15초
# 재시도 없이 한 번만(total_max_attempts=1), 한 호출은 최대 2+3초
LOGS = boto3.client("logs", config=Config(connect_timeout=2, read_timeout=3, retries={"total_max_attempts": 1}))


def message(alarm):
    raw = f"[{alarm['NewStateValue']}] {alarm['AlarmName']}: {alarm['NewStateReason']}"
    guide = GUIDE.get(alarm["AlarmName"])
    # 원문 예: "... 1 datapoint [3.0 (15/12/26 06:25:00)] was greater than ..." (구간 시작, UTC)
    m = re.search(r"\[([\d.]+) \((\d\d/\d\d/\d\d \d\d:\d\d:\d\d)\)", alarm["NewStateReason"])
    if alarm["NewStateValue"] != "ALARM" or not guide or not m:
        return raw  # 예상과 다른 형식이면 원문 그대로 (알림이 빠지는 것보다 낫다)
    try:
        start = datetime.strptime(m.group(2), "%d/%m/%y %H:%M:%S").replace(tzinfo=timezone.utc)
        period = int(alarm["Trigger"]["Period"])
        count, threshold = float(m.group(1)), float(alarm["Trigger"]["Threshold"])
    except (ValueError, KeyError, TypeError):
        return raw  # 날짜·숫자가 이상해도 원문으로 보낸다
    end = start + timedelta(seconds=period)
    return "\n\n".join([
        f"**{guide[0]}**",
        f"- 언제: {start.astimezone(KST):%m/%d %H:%M}~{end.astimezone(KST):%H:%M} (KST, {period // 60}분 구간)",
        f"- 몇 건: {count:g}건 (이 구간만, 기준 {threshold:g}건 이상. 이후 오류는 알람이 풀릴 때까지 다시 안 알림)",
        *top_errors(start, end),
        f"- 확인: {guide[1]}",
        f"원문: {raw}",
    ])


def top_errors(start, end):
    """알람 구간의 5xx 줄을 경로·상태 코드별로 세어 상위 3개. 조회 실패 시 빈 목록(카드는 그대로 보냄)."""
    deadline = time.monotonic() + LOOKUP_SECONDS
    query = {"logGroupName": os.environ["LOG_GROUP"], "filterPattern": '"HTTP/1.1\\" 5"',
             "startTime": int(start.timestamp() * 1000),
             "endTime": int(end.timestamp() * 1000) - 1}  # endTime은 포함이라 다음 구간 첫 1ms 제외
    hits = Counter()
    try:
        while True:  # 빈 페이지에 nextToken만 오는 경우가 있어 한도 안에서 다음 페이지를 읽는다
            page = LOGS.filter_log_events(**query)
            for e in page.get("events", []):
                if m := re.search(r'"(\S+) (\S+) HTTP/1\.1" (5\d\d)\b', e["message"]):
                    hits[f"{m[1]} {m[2].split('?')[0]} {m[3]}"] += 1
            if not page.get("nextToken"):
                break
            if time.monotonic() > deadline:
                return [f"- 어떤 오류: `{k}` × {n}+ (일부만 셈)" for k, n in hits.most_common(3)]
            query["nextToken"] = page["nextToken"]
    except Exception as e:  # 권한·시간 초과 등: 오류 목록만 빼고 보낸다
        print(f"top_errors skipped: {type(e).__name__}: {e}")
        return []
    return [f"- 어떤 오류: `{k}` × {n}" for k, n in hits.most_common(3)] or ["- 어떤 오류: 로그에서 못 찾음"]


def handler(event, context):
    for record in event["Records"]:  # SNS는 메시지를 Records 목록에 담아 보낸다
        alarm = json.loads(record["Sns"]["Message"])  # 알람 내용은 JSON 문자열로 들어온다
        try:
            text = message(alarm)
        except Exception as e:  # 문구 만들기에서 무슨 일이 나도 원문 알림은 보낸다
            print(f"message fallback: {type(e).__name__}: {e}")
            text = f"[{alarm.get('NewStateValue')}] {alarm.get('AlarmName')}: {alarm.get('NewStateReason')}"
        card = {"type": "message", "attachments": [{
            "contentType": "application/vnd.microsoft.card.adaptive", "contentUrl": None,
            "content": {"$schema": "http://adaptivecards.io/schemas/adaptive-card.json",
                        "type": "AdaptiveCard", "version": "1.2",
                        "body": [{"type": "TextBlock", "text": text, "wrap": True}]}}]}
        req = urllib.request.Request(os.environ["TEAMS_WEBHOOK"], data=json.dumps(card).encode(),
                                     headers={"Content-Type": "application/json"})
        urllib.request.urlopen(req, timeout=5).close()  # 실패하면 예외 → Lambda가 자동 재시도
