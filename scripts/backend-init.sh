#!/bin/bash
# ===== Backend EC2 첫 부팅 스크립트 (user_data, root로 1회 실행) =====
# 로그 확인: 서버에서 /var/log/cloud-init-output.log
set -euxo pipefail # 오류 나면 즉시 중단(-e), 미정의 변수 금지(-u), 실행 명령 기록(-x), 파이프 중간 실패도 오류 처리

# 1) 스왑 2GB: t3.small(2GB 메모리)에서 API·Celery·Redis가 순간적으로 메모리를 넘겨도 프로세스가 죽지 않게
dd if=/dev/zero of=/swapfile bs=1M count=2048
chmod 600 /swapfile
mkswap /swapfile
swapon /swapfile
echo '/swapfile swap swap defaults 0 0' >> /etc/fstab # 재부팅 후에도 유지

# 2) Docker 설치 (Amazon Linux 2023 공식 저장소) 후 부팅 시 자동 시작
dnf install -y docker
systemctl enable --now docker

# 3) Docker Compose 플러그인: AL2023 저장소에 없어서 GitHub 공식 릴리스에서 버전을 고정해 설치
COMPOSE_VERSION="v5.8.1"
PLUGIN_DIR=/usr/local/lib/docker/cli-plugins
mkdir -p "$PLUGIN_DIR"
cd /tmp
curl -fsSLO "https://github.com/docker/compose/releases/download/${COMPOSE_VERSION}/docker-compose-linux-x86_64"
curl -fsSL "https://github.com/docker/compose/releases/download/${COMPOSE_VERSION}/checksums.txt" -o compose-checksums.txt
grep ' \*\?docker-compose-linux-x86_64$' compose-checksums.txt | sha256sum -c - # 체크섬이 다르면 여기서 중단
install -m 755 docker-compose-linux-x86_64 "$PLUGIN_DIR/docker-compose"
docker compose version

# 블록별 핵심
# - set -euxo pipefail: 중간에 하나라도 실패하면 바로 멈춰요. 반쯤 설치된 서버가 "성공"처럼 보이는 걸 막아요.
# - Compose 버전 v5.8.1: 방금 GitHub 최신 릴리스를 조회해서 정했어요. 버전을 고정해야 서버를 다시 만들어도 같은 결과가 나와요.
# - sha256sum -c: 공식 체크섬 목록과 내려받은 파일을 비교해요. 다르면 set -e 때문에 스크립트가 중단돼요.
# - 인터넷 접근은 모두 HTTPS(443)라서 지금 보안 그룹 아웃바운드로 충분해요.