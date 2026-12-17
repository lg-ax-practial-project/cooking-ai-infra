#!/bin/bash
# ===== H21: 배포 전 OS 패키지 취약점 검사 (Jenkins Detect 단계에서 실행) =====
# Jenkins 환경 변수 NEW_DIGEST(새 이미지 digest), ECR_REPO, AWS_REGION을 사용한다.
# 결과를 stdout에 한 줄로 출력: PASS | WAIT | BLOCK <CRITICAL 개수> | FAILOPEN <이유>
# 안내문은 전부 stderr(>&2)로 보낸다. Jenkins가 stdout만 판단에 쓰기 때문.
set -uo pipefail # -e는 쓰지 않음: AWS 조회 실패도 직접 판단해야 하므로

GRACE_SEC=600 # [조건1] 스캔이 push 후 10분 넘게 안 끝나면 기다리지 않고 통과(fail-open)

# 0) digest 형식 확인 (AWS 명령에 그대로 들어가므로 먼저 검사) [조건5]
if ! [[ "$NEW_DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]]; then
  echo "digest 형식이 예상과 다름: $NEW_DIGEST" >&2
  exit 1
fi

# 1) 목차(index)를 태그가 아니라 digest로 읽어 linux/amd64 실제 이미지 하나 고르기 [조건2]
MANIFEST=$(aws ecr batch-get-image --repository-name "$ECR_REPO" --region "$AWS_REGION" \
  --image-ids imageDigest="$NEW_DIGEST" \
  --accepted-media-types application/vnd.oci.image.index.v1+json application/vnd.docker.distribution.manifest.list.v2+json application/vnd.oci.image.manifest.v1+json application/vnd.docker.distribution.manifest.v2+json \
  --query 'images[0].imageManifest' --output text) || { echo "FAILOPEN manifest-read"; exit 0; }

# 목차면 linux/amd64 항목이 정확히 1개일 때만 사용(빌드 증명서 unknown/unknown 자동 제외), 단일 이미지면 자기 자신
SCAN_DIGEST=$(printf '%s' "$MANIFEST" | python3 -c '
import json, os, sys
m = json.load(sys.stdin)
if "manifests" not in m:
    print(os.environ["NEW_DIGEST"])
else:
    c = [x["digest"] for x in m["manifests"]
         if x.get("platform", {}).get("os") == "linux" and x.get("platform", {}).get("architecture") == "amd64"]
    print(c[0] if len(c) == 1 else "")
') || SCAN_DIGEST=""
[ -n "$SCAN_DIGEST" ] || { echo "FAILOPEN platform-unclear"; exit 0; }

# 2) 그 이미지의 스캔 결과 조회 (실패 원인을 구분하려고 오류 메시지를 따로 받음)
ERR=$(mktemp)
SCAN=$(aws ecr describe-image-scan-findings --repository-name "$ECR_REPO" --region "$AWS_REGION" \
  --image-id imageDigest="$SCAN_DIGEST" --output json 2>"$ERR")
RC=$?
if [ $RC -ne 0 ]; then
  if grep -q ScanNotFoundException "$ERR"; then STATUS=NOT_STARTED; else rm -f "$ERR"; echo "FAILOPEN scan-read"; exit 0; fi
else
  # [조건5] CRITICAL 칸이 없으면 0으로 봄 (COMPLETE일 때만 아래에서 사용)
  # 기한부 예외(TS-075): 아래 CVE는 기한까지 CRITICAL 개수에서 뺀다. 기한이 지나면 자동으로 다시 막힘
  read -r STATUS CRITICAL < <(printf '%s' "$SCAN" | python3 -c '
import json, sys, datetime
ALLOW = {"CVE-2026-151128", "CVE-2026-151129"}  # perl Module::Load, Debian 수정본 없음 (TS-075)
ALLOW_UNTIL = "2026-12-24"                       # 이 날짜(UTC)까지만 예외
d = json.load(sys.stdin)
# TS-076: 칸이 있는데 값이 null이면 .get(k, 기본값)도 None을 줌 → "or 기본값"으로 받음
status = (d.get("imageScanStatus") or {}).get("status") or "UNKNOWN"
f = d.get("imageScanFindings") or {}
if status == "COMPLETE" and (d.get("imageScanFindings", {}) is None or f.get("findingSeverityCounts", {}) is None):
    status = "NO_COUNTS"  # 검사는 끝났는데 집계가 null: 0건으로 보지 않고 FAILOPEN으로 표시
critical = (f.get("findingSeverityCounts") or {}).get("CRITICAL") or 0
if datetime.datetime.now(datetime.timezone.utc).date().isoformat() <= ALLOW_UNTIL:
    allowed = sum(1 for x in (f.get("findings") or []) if isinstance(x, dict) and x.get("severity") == "CRITICAL" and x.get("name") in ALLOW)
    if allowed:
        print(f"기한부 예외로 뺀 CRITICAL: {allowed}건 (~{ALLOW_UNTIL})", file=sys.stderr)
    critical -= allowed
print(status, max(critical, 0))
')
fi
rm -f "$ERR"

# 3) 판정
case "$STATUS" in
  COMPLETE)
    if [ "${CRITICAL:-0}" -gt 0 ]; then echo "BLOCK $CRITICAL"; else echo "PASS"; fi ;;
  NOT_STARTED|PENDING|IN_PROGRESS)
    # [조건1] 아직 검사 중: push된 지 10분 안이면 다음 실행(2분 뒤)에 다시 확인
    PUSHED=$(aws ecr describe-images --repository-name "$ECR_REPO" --region "$AWS_REGION" \
      --image-ids imageDigest="$NEW_DIGEST" --query 'imageDetails[0].imagePushedAt' --output text) || PUSHED=""
    AGE=$(( $(date +%s) - $(date -d "$PUSHED" +%s 2>/dev/null || echo 0) ))
    if [ -n "$PUSHED" ] && [ "$AGE" -lt "$GRACE_SEC" ]; then echo "WAIT"; else echo "FAILOPEN scan-timeout"; fi ;;
  *)
    echo "FAILOPEN status-$STATUS" ;; # FAILED·UNSUPPORTED_IMAGE 등
esac
