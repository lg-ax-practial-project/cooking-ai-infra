<div align="center">

# cooking-ai-infra

**원샷원쿡(One-Shot One-Cook)을 위한 AWS 인프라와 자동 롤백 배포 파이프라인**

Terraform으로 만들고, GitHub Actions로 빌드하고, Jenkins와 AWS SSM으로 배포합니다.
SSH 없이, 공개 웹훅 없이, NAT Gateway 없이.

[![Terraform](https://img.shields.io/badge/Terraform-%3E%3D1.10-7B42BC?logo=terraform&logoColor=white)](versions.tf)
[![AWS Provider](https://img.shields.io/badge/AWS_provider-~%3E6.0-FF9900?logo=amazonwebservices&logoColor=white)](versions.tf)
[![Region](https://img.shields.io/badge/region-ap--southeast--2-232F3E?logo=amazonwebservices&logoColor=white)](providers.tf)
[![CI](https://img.shields.io/badge/CI-GitHub_Actions-2088FF?logo=githubactions&logoColor=white)](#배포-파이프라인)
[![CD](https://img.shields.io/badge/CD-Jenkins_%2B_SSM-D24939?logo=jenkins&logoColor=white)](jenkins/Jenkinsfile)
[![Security](https://img.shields.io/badge/deploy_gate-ECR_scan_CRITICAL_block-2E7D32?logo=amazonwebservices&logoColor=white)](jenkins/scan-gate.sh)

</div>

---

LG AX 실전 프로젝트 팀 **오맡기세(5MAKASE)** 의 인프라 저장소입니다. 앱 코드와 CI 워크플로는 팀 모노레포 [`one-shot-one-cook`](https://github.com/lg-ax-practial-project/one-shot-one-cook)에 있고, 이 저장소는 그 앱이 돌아가는 AWS 자원과 배포 파이프라인의 CD 쪽을 맡습니다.

## 목차

- [한눈에 보기](#한눈에-보기)
- [아키텍처](#아키텍처)
- [배포 파이프라인](#배포-파이프라인)
- [설계 결정과 트레이드오프](#설계-결정과-트레이드오프)
- [보안 모델](#보안-모델)
- [관측과 알림](#관측과-알림)
- [비용 가드레일](#비용-가드레일)
- [저장소 구조](#저장소-구조)
- [시작하기](#시작하기)
- [현황과 로드맵](#현황과-로드맵)

## 한눈에 보기

| | |
| --- | --- |
| **IaC** | Terraform, S3 원격 상태 + S3 네이티브 잠금(`use_lockfile`, DynamoDB 없음) |
| **CI** | GitHub Actions → OIDC로 임시 자격 증명 → ECR push (장기 키 없음) |
| **CD** | Jenkins가 2분마다 ECR을 **당겨서(pull) 감지** → SSM Run Command로 배포 → `/ready` 검증 → 실패 시 자동 롤백 |
| **배포 단위** | 이미지 **digest** (태그 = 커밋 SHA, 태그 변경 불가 `IMMUTABLE`) |
| **런타임** | 백엔드 EC2 1대 (`t3.small`, Docker Compose: api · worker · redis) |
| **DB** | RDS PostgreSQL 16 + pgvector (프라이빗 서브넷, 백엔드에서만 접속) — 2026-12-15 학원 PostgreSQL에서 전환 |
| **프런트·진입점** | CloudFront 한 주소: 화면은 S3, API(`/v1/*`)는 VPC 오리진으로 백엔드 |
| **서버 접속** | AWS SSM만 사용. SSH(22)와 Jenkins(8080)는 인터넷에 열지 않음 |
| **관측** | CloudWatch 로그(7일) · 5xx 알림(이메일 + Teams 한글 카드, 오류 경로·코드 자동 집계) · 대시보드 · RDS Performance Insights(7일) · 배포 결과를 GitHub 커밋 상태와 Teams로 표시 |

## 아키텍처

```mermaid
flowchart LR
    user["사용자 폰·PC"] --> cf["CloudFront<br/>(HTTPS)"]
    cf -- "화면 파일" --> s3["S3 웹 버킷<br/>(비공개, OAC)"]
    cf -- "/v1/* (VPC 오리진)" --> be

    subgraph vpc["VPC 10.0.0.0/16 · ap-southeast-2 (NAT 없음)"]
        be["백엔드 EC2 t3.small<br/>api · worker · redis"]
        jk["Jenkins EC2 t3.small<br/>(들어오는 포트 없음)"]
        rds[("RDS PostgreSQL 16<br/>+ pgvector (프라이빗)")]
    end

    jk -- "SSM Run Command" --> be
    jk -- "최신 digest 조회" --> ecr["ECR<br/>cooking-ai-backend"]
    be -- "이미지 pull (digest)" --> ecr
    be -- "비밀값 조회" --> ssm["SSM Parameter Store"]
    be -- "5432" --> rds
    be -. "12/15 전환 전" .-> db[("학원 PostgreSQL")]
    be -- "로그" --> cw["CloudWatch<br/>로그 · 5xx 알림 · 대시보드"]
    cw -- "SNS" --> lambda["Lambda<br/>카드 형식 변환"]
    lambda --> teams["Teams 팀 채팅"]
    jk -- "배포 결과" --> teams
```

- **네트워크**: 퍼블릭 서브넷 2개(`10.0.1.0/24`, `10.0.2.0/24`)와 프라이빗 서브넷 2개(`10.0.11.0/24`, `10.0.12.0/24`), 두 가용 영역(2a·2b). 두 EC2는 퍼블릭 서브넷에서 인터넷 게이트웨이로 바로 나갑니다.
- **진입점**: CloudFront는 HTTP를 HTTPS로 넘기고(`redirect-to-https`), `/v1/*`만 백엔드로 보냅니다. 모든 응답에 AWS 관리형 보안 헤더 정책(HSTS·`X-Frame-Options`·`nosniff`·`Referrer-Policy` 등)을 붙입니다. 백엔드 보안 그룹의 8080 인바운드는 **CloudFront VPC 오리진 보안 그룹에서 오는 연결 하나뿐**입니다(초기 개발용 IP 직접 허용은 2026-12-14 비활성화, 코드에 주석으로 남김).
- **EC2 공통**: IMDSv2 강제(`http_tokens = required`), 루트 볼륨 gp3 20GB 암호화, 첫 부팅 때 스왑 2GB.

## 배포 파이프라인

```mermaid
sequenceDiagram
    autonumber
    participant Dev as 개발자
    participant GH as GitHub (머지 큐 + Actions)
    participant ECR as Amazon ECR
    participant JK as Jenkins
    participant BE as 백엔드 EC2

    Dev->>GH: PR
    GH->>GH: CI 통과 → 머지 큐 병합 → main CI
    GH->>ECR: OIDC 임시 자격 증명으로 push (태그 = 커밋 SHA)
    loop 2분마다
        JK->>ECR: 최신 이미지 digest 조회
    end
    JK->>JK: 현재 배포본·실패 기록과 비교 (같으면 건너뜀)
    JK->>BE: SSM Run Command: 배포 (서버 잠금 flock)
    BE->>ECR: digest로 pull → docker compose up
    JK->>BE: SSM Run Command: /ready 확인
    alt 통과
        JK->>GH: deploy/dev = success
    else 배포 또는 검증 실패
        JK->>BE: 직전 이미지로 롤백
        alt 롤백 성공
            JK->>GH: deploy/dev = failure
        else 롤백도 실패
            JK->>GH: deploy/dev = error + 이슈 생성
        end
    end
```

- **같은 이미지 재시도 방지**: 마지막으로 실패한 digest 하나를 서버에 기록하고, 다음 감지에서 그 이미지는 다시 배포하지 않습니다.
- **직렬화**: 배포·검증·롤백 명령은 SSM 호출마다 백엔드의 `flock` 잠금을 잡아 순서대로만 실행됩니다. Jenkins도 동시 빌드를 막습니다(`disableConcurrentBuilds`).
- **배포 후 점검**: `/ready`(Redis + 기록 저장소 PostgreSQL 연결 확인)가 배포 판정 기준입니다. 12/13 기록 저장소를 PostgreSQL로 옮긴 뒤로 DB 장애는 `/ready` 실패 → 배포 실패·롤백으로 이어집니다. Jenkins Verify의 PostgreSQL 별도 점검은 경고만 남깁니다.
- **결과 표시**: GitHub 상태·이슈는 보고 요청이 성공해야 표시되며, 보고 실패는 배포 결과를 바꾸지 않습니다(빌드는 UNSTABLE).

## 설계 결정과 트레이드오프

| 결정 | 이유 | 감수한 것 |
| --- | --- | --- |
| **Pull 방식 CD** (Jenkins가 ECR을 2분마다 조회) | 공개 웹훅이 필요 없어 Jenkins에 들어오는 포트를 하나도 열지 않음 | 감지 주기 2분이 더해짐 (병합 후 반영 시간 = CI + 감지 대기 + 기동·검증) |
| **SSH 대신 SSM** | 키 관리·포트 개방 없이 IAM 권한으로 접속과 명령 실행을 통제 | SSM 에이전트와 IAM 설정에 의존 |
| **digest 기준 배포 + IMMUTABLE 태그** | 같은 태그가 다른 이미지를 가리키는 일을 원천 차단, 롤백 대상이 정확함 | 태그 재사용 불가 |
| **NAT Gateway 없음** (EC2를 퍼블릭 서브넷에) | NAT Gateway 상시 요금 회피 | 서버가 퍼블릭 서브넷에 있으므로 보안 그룹·IMDSv2로 방어 |
| **CloudFront VPC 오리진** | 백엔드 8080을 인터넷 전체에 열지 않고 HTTPS 진입점 제공 | CloudFront↔EC2 구간은 AWS 내부 HTTP |
| **S3 네이티브 상태 잠금** | Terraform 1.10+ `use_lockfile`로 DynamoDB 테이블 불필요 | Terraform 1.10 미만 사용 불가 |
| **EC2 1대 + Compose** (`t3.small` + 스왑) | 시연 규모에 맞는 최소 비용 | 단일 인스턴스라 고가용성 없음 |
| **RDS PostgreSQL** (Single-AZ, `db.t4g.micro`) | 처음엔 비용 때문에 학원 공용 PostgreSQL을 썼으나, 용량 한계·간헐 연결 실패(`/ready` 503)로 12/15 이전. 처음부터 `DATABASE_URL` 하나로 교체 가능하게 설계해 코드 변경 없이 SSM 값만 바꿈 | 크레딧 비용, 단일 AZ(고가용성 없음) |

## 보안 모델

**저장소는 공개되어 있어도 안전하도록** 설계했습니다. 실행에 필요한 열쇠는 모두 Git 밖에 있습니다.

| 누군가 이 저장소를 클론해서 | 결과 |
| --- | --- |
| `terraform init`·`apply`를 그대로 실행하면 | `backend.tf`가 이 계정의 상태 버킷을 가리키므로 권한이 없으면 `init`부터 실패. 자기 계정에서 쓰려면 버킷 이름을 바꿔 별도 상태로 시작해야 하고, 그때는 그 사람 계정에 별도 구성이 생김 |
| 상태 버킷에 접근하려 하면 | 퍼블릭 접근 4종 차단 + 서버 측 암호화(AES256), 이 계정의 권한 없이는 읽을 수 없음 |
| 자기 저장소에서 Actions로 ECR push를 시도하면 | OIDC 역할이 `aud = sts.amazonaws.com`이고 **모노레포 `main` 브랜치**에서 온 토큰만 신뢰 |
| Jenkins 스크립트를 실행하면 | SSM 명령은 이 계정 권한이 있어야 하고, 대상도 `Role=backend` 태그 인스턴스로 제한 |
| 서버에 직접 접속하려 하면 | SSH 22·Jenkins 8080 미개방, 백엔드 8080은 CloudFront VPC 오리진에서 오는 연결만(직접 IP 허용 없음) |
| DB에 접속하려 하면 | RDS는 프라이빗 서브넷·백엔드 보안 그룹에서만 5432. 팀원은 전용 IAM 사용자로 SSM 포트 포워딩(목적지 RDS 5432 고정 문서 `cooking-ai-rds-tunnel`)만 가능하고, 셸·다른 문서·다른 인스턴스는 거부 |

**최소 권한 요약**

- GitHub Actions ECR 역할: 이미지 업로드에 필요한 ECR 동작(+ 업로드 확인용 조회).
- GitHub Actions 웹 배포 역할: 웹 버킷 목록 조회·객체 쓰기·삭제와 CloudFront 무효화.
- Jenkins 역할: AWS 관리형 `AmazonSSMManagedInstanceCore` + ECR 조회 + `Role=backend` 인스턴스에만 SSM 명령 실행, 명령 결과 조회(리소스 지정 불가 동작이라 `*`). 백엔드 비밀값은 **명시적 Deny**로 읽지 못함.
- 백엔드 역할: AWS 관리형 `AmazonSSMManagedInstanceCore`·`AmazonEC2ContainerRegistryPullOnly` + `/cooking-ai/backend/` 비밀값 읽기 + 로그 쓰기(로그 스트림 생성·이벤트 전송).
- DB 통로 사용자(`cooking-ai-db-tunnel`): 백엔드 인스턴스에 `cooking-ai-rds-tunnel` 문서로 세션 시작, 자기 세션 종료만([`db_tunnel_user.tf`](db_tunnel_user.tf)). 접속 키는 Terraform 밖에서 만들어 대면 전달. DB 안에서는 역할을 나눔(소유자 `oneshot_owner` + 팀원별 로그인 계정).
- Teams 알림 Lambda: 자기 로그 쓰기 + 백엔드 로그 그룹 검색(`logs:FilterLogEvents`) 하나.

**비밀값**: SSM Parameter Store `/cooking-ai/backend/` 아래 SecureString으로 두고, 배포·롤백 스크립트가 실행 시점에 읽어 컨테이너에 전달합니다. 저장소에는 이름만 있습니다.

`DATABASE_URL` · `DEMO_TOKEN_01` · `DEMO_TOKEN_02` · `GEMINI_API_KEY` · `OPENAI_API_KEY` · `YOUTUBE_API_KEY` · `APP_JWT_SECRET` · `GOOGLE_CLIENT_ID` · `GOOGLE_CLIENT_SECRET` · `GOOGLE_REDIRECT_URI` · `KAKAO_REST_API_KEY` · `KAKAO_CLIENT_SECRET` · `KAKAO_REDIRECT_URI` · `THINQ_PAT` · `THINQ_CLIENT_ID` · `THINQ_API_KEY` · `THINQ_LOGIN_SYNC_ENABLED`

**Git에 올리지 않는 것**: `terraform.tfvars`, `*.tfstate`, `*.tfplan`, `.env`는 `.gitignore`로 막고, AWS 자격 증명·계정 번호·서버 IP는 문서·코드에 쓰지 않는 규칙으로 지킵니다(`.gitignore`는 파일 이름만 거르고 내용은 검사하지 않음).

## 관측과 알림

| 무엇을 | 어떻게 | 정의 |
| --- | --- | --- |
| 애플리케이션 로그 | CloudWatch 로그 그룹, 7일 보관 | [`logs.tf`](logs.tf) |
| 서버 오류 | 백엔드 접근 로그에서 5xx 응답이 5분 동안 1건 이상이면 SNS 이메일 (구독 확인 필요) | [`alerts.tf`](alerts.tf) |
| 서버 오류 → 팀 채팅 | 같은 SNS 토픽을 Lambda가 구독해 Teams 한글 카드로 전송: 한국 시각 5분 구간, 건수, 그 구간의 오류 경로·상태 코드 상위 3개(백엔드 로그 검색, 4초 한도), 확인 방법. 조회·해석이 실패해도 원문 카드는 보냄 | [`teams_alarm.tf`](teams_alarm.tf), [`lambda/teams_alarm.py`](lambda/teams_alarm.py) |
| 시연 대시보드 | CloudWatch 대시보드 `cooking-ai-dev` (CloudFront 요청 수 등) | [`dashboard.tf`](dashboard.tf) |
| DB 성능 | RDS Performance Insights(DB 부하·상위 SQL, 7일 보관 무료) | [`rds.tf`](rds.tf) |
| 배포 결과 | 모노레포 커밋 옆 `deploy/dev` 상태, 롤백 실패 시 이슈. 같은 결과를 Teams 카드로도 전송. 알림이 실패해도 배포 결과·롤백은 바뀌지 않음(UNSTABLE 표시만) | [`jenkins/github-report.sh`](jenkins/github-report.sh), [`jenkins/teams-report.sh`](jenkins/teams-report.sh) |
| CI 실패·웹 배포 | 모노레포 main의 CI·web-deploy가 실패하거나 web-deploy가 성공하면 Teams 카드(커밋 작성자 표시, 모노레포 `notify-failure.yml`) | 모노레포 |
| 컨테이너 로그 크기 | json-file 로그 회전 (모노레포 `compose.ec2.yaml`) | 모노레포 |

## 비용 가드레일

- **월 예산 알림**: 실제 비용 50% 초과, 월말 예측 100% 초과 시 이메일. 크레딧을 빼고 계산해서 크레딧이 줄어드는 속도를 볼 수 있습니다([`budget.tf`](budget.tf)).
- **만들지 않는 것**: NAT Gateway, ALB.
- **RDS**: `db.t4g.micro` Single-AZ + gp3 20GB, 크레딧 차감(2026-12-14 결정). 발표 뒤 정리 대상.
- **자동 정리**: ECR은 태그 이미지 최근 20개만 보관하고 태그 없는 이미지는 push 후 7일에 만료(태그 이미지가 아직 참조하는 하위 이미지는 AWS가 남김). 배포 스크립트는 컨테이너 기동 뒤 서버에서 안 쓰는 이미지를 지웁니다(롤백 때는 ECR에서 다시 받음).
- **CloudFront**: `PriceClass_200`(한국 포함, 가장 비싼 일부 지역 제외).
- **Teams 알림 Lambda**: 알람이 ALARM으로 바뀔 때만 실행(최대 5분에 1번). Lambda 상시 무료 한도(월 100만 요청) 안이고 로그는 7일 보관.

> 예산 알림은 비용 발생을 **막지 않습니다**. 알림을 받으면 사람이 조치해야 합니다.

## 저장소 구조

```text
.
├── bootstrap/            # 원격 상태용 S3 버킷 (최초 1회)
├── backend.tf            # S3 원격 상태 + 네이티브 잠금
├── versions.tf           # Terraform·프로바이더 버전 고정
├── providers.tf          # 리전, 공통 태그
├── variables.tf          # 입력 변수 (예시: terraform.tfvars.example)
├── network.tf            # VPC, 서브넷 4개, 라우팅
├── security_groups.tf    # 백엔드·Jenkins 보안 그룹
├── iam.tf                # EC2 역할 (백엔드, Jenkins)
├── github_oidc.tf        # GitHub Actions OIDC 역할 (ECR push, 웹 배포)
├── ecr.tf                # 이미지 저장소 + 정리 정책
├── ec2.tf                # 백엔드(+ 고정 IP), Jenkins 인스턴스
├── cloudfront.tf         # 웹 버킷, CloudFront, VPC 오리진, 보안 헤더
├── rds.tf                # RDS PostgreSQL 16 (프라이빗, 암호화, 삭제 보호, Performance Insights)
├── db_tunnel_user.tf     # 팀원 DB 통로: RDS 5432 고정 세션 문서 + 전용 IAM 사용자
├── logs.tf               # CloudWatch 로그
├── alerts.tf             # 5xx 알림
├── teams_alarm.tf        # 5xx 알림 → Lambda → Teams
├── dashboard.tf          # CloudWatch 대시보드
├── budget.tf             # 예산 알림
├── lambda/
│   └── teams_alarm.py    # SNS 알람 → Teams 한글 카드(오류 경로·코드 집계)
├── scripts/
│   ├── backend-init.sh   # 백엔드 첫 부팅: 스왑, Docker, Compose(체크섬 검증)
│   └── jenkins-init.sh   # Jenkins 첫 부팅: 스왑, Java 21, Jenkins
└── jenkins/
    ├── Jenkinsfile       # Detect → Deploy → Verify, 실패 시 롤백
    ├── run-on-backend.sh # SSM Run Command 실행 + 서버 잠금
    ├── backend-deploy.sh # 서버에서 실행: 비밀값 조회, digest pull, compose up
    ├── backend-rollback.sh
    ├── github-report.sh  # 배포 결과를 GitHub에 표시
    └── teams-report.sh   # 배포 결과를 Teams 팀 채팅에 표시
```

## 시작하기

**필요한 것**: Terraform 1.10 이상, AWS CLI v2(`aws login` 지원 버전), 대상 AWS 계정 권한.

```powershell
# 1. AWS 임시 자격 증명 (코드에 프로필을 적지 않으므로 실행하는 쪽에서 지정)
aws login --profile cooking --region ap-southeast-2
$env:AWS_PROFILE = "cooking"

# 2. (최초 1회) 상태 보관용 S3 버킷
cd bootstrap
terraform init
terraform apply
cd ..

# 3. 변수 파일 준비: 예시를 복사해 실제 값 입력
Copy-Item terraform.tfvars.example terraform.tfvars

# 4. 인프라
terraform init
terraform plan     # 바뀔 내용을 먼저 확인
terraform apply    # plan을 검토한 뒤에만
```

- `terraform.tfvars`에는 예시에 없는 `alert_email`(5xx 알림 받을 주소)과 `teams_webhook_url`(Teams 워크플로 웹훅 URL, 비밀값)도 넣어야 합니다. 기본값이 없습니다.
- `backend.tf`의 상태 버킷 이름은 이 계정 것입니다. 다른 계정에서 쓰려면 bootstrap에서 만든 버킷 이름으로 바꿉니다.
- Jenkins는 이 저장소의 `jenkins/` 스크립트를 직접 읽어 실행합니다. Jenkins 작업 설정과 자격 증명(GitHub 토큰 `github-deploy-status-token`, Teams 웹훅 `teams-webhook-url`)은 저장소 밖에서 관리합니다.

## 현황과 로드맵

- [x] Terraform 기반: 네트워크, IAM, ECR, EC2, 원격 상태
- [x] GitHub Actions CI → OIDC → ECR
- [x] Jenkins 자동 배포, `/ready` 검증, 자동 롤백, 실패 이미지 재배포 방지
- [x] CloudFront 웹 시연 주소 (HTTPS, VPC 오리진)
- [x] 머지 큐, 배포 결과 GitHub 표시, 배포·롤백 잠금
- [x] CloudWatch 로그 · 5xx 알림 · 대시보드, ECR 정리 정책
- [x] Teams 팀 채팅 알림: 배포 결과 · main CI 실패 · 웹 배포 성공 · 5xx 알람
- [x] RDS PostgreSQL 전환 (2026-12-14 구축, 2026-12-15 주 DB 전환: 덤프·복원·대조 diff 0 → `DATABASE_URL` 교체)
- [x] 팀원 DB 접속: SSM 포트 포워딩 전용 통로 + DB 역할 분리
- [x] 실폰 E2E 시험 (2026-12-15)
- [x] 하드닝 마무리: 8080 직접 허용 제거, CloudFront 보안 헤더, RDS Performance Insights, 알람 카드 오류 집계
- [ ] 파이프라인 변경 동결 (2026-12-16부터)
- [ ] 발표 (2026-12-22) 후 `terraform destroy`로 앱 인프라 정리 (상태 버킷은 `prevent_destroy`라 별도 정리)

---

<div align="center">

LG AX 실전 프로젝트 · 팀 오맡기세(5MAKASE)

</div>
