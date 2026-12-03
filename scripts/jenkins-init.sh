#!/bin/bash
# ===== Jenkins EC2 첫 부팅 스크립트 (user_data, root로 1회 실행) =====
# 로그 확인: 서버에서 /var/log/cloud-init-output.log
set -euxo pipefail # 오류 나면 즉시 중단, 미정의 변수 금지, 명령 기록, 파이프 중간 실패도 오류

# 1) 스왑 2GB: t3.small(2GB)에서 Jenkins(Java)가 메모리를 넘겨도 죽지 않게 (공식 권장은 4GB 이상)
dd if=/dev/zero of=/swapfile bs=1M count=2048
chmod 600 /swapfile
mkswap /swapfile
swapon /swapfile
echo '/swapfile swap swap defaults 0 0' >> /etc/fstab

# 2) Java 21 (Amazon Corretto, 서버용 headless): 현재 Jenkins LTS는 Java 21 이상 필요
#    fontconfig: Jenkins 공식 설치 안내에 포함된 글꼴 라이브러리, git: Jenkinsfile을 저장소에서 가져올 때 필요
dnf install -y java-21-amazon-corretto-headless fontconfig git

# 3) Jenkins LTS 저장소 등록 + 서명 키 등록 (패키지가 진짜 Jenkins 것인지 확인)
curl -fsSL -o /etc/yum.repos.d/jenkins.repo https://pkg.jenkins.io/rpm-stable/jenkins.repo
rpm --import https://pkg.jenkins.io/rpm-stable/repodata/repomd.xml.key

# 4) Jenkins 설치 후 서비스로 등록하고 바로 시작 (재부팅해도 자동 시작)
dnf install -y jenkins
systemctl daemon-reload
systemctl enable --now jenkins
