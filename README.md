# cooking-ai-infra

LG AX 실전 프로젝트 팀 오맡기세(5MAKASE)의 **원샷원쿡** 서비스를 위한 AWS 인프라 저장소입니다. Terraform으로 시드니 리전(`ap-southeast-2`)의 인프라를 관리하고, Jenkins 배포·롤백 스크립트를 함께 보관합니다.

## 앱 저장소와의 관계

앱 코드와 CI 워크플로는 팀 저장소 `one-shot-one-cook`에 있습니다. 이 저장소는 그 앱이 돌아가는 AWS 자원(네트워크, EC2, ECR, CloudFront, 모니터링)과 배포 파이프라인의 CD 쪽(Jenkins)을 정의합니다.

## 구성도

```mermaid
flowchart LR
    user["사용자 폰·PC"] --> cf["CloudFront<br/>(HTTPS)"]
    cf -- "화면 파일" --> s3["S3 웹 버킷"]
    cf -- "/v1/* (VPC 오리진)" --> be

    subgraph vpc["VPC · ap-southeast-2 (NAT 없음)"]
        be["백엔드 EC2 t3.small<br/>api · worker · redis"]
        jk["Jenkins EC2 t3.small<br/>(들어오는 포트 없음)"]
    end

    jk -- "SSM Run Command" --> be
    jk -- "최신 digest 조회" --> ecr["ECR<br/>cooking-ai-backend"]
    be -- "이미지 pull" --> ecr
    be -- "비밀값 조회" --> ssm["SSM Parameter Store"]
    be -- "포트 3310" --> db[("학원 PostgreSQL")]
    be -- "로그" --> cw["CloudWatch<br/>로그·5xx 알림·대시보드"]
```

## 배포 흐름

```mermaid
flowchart TD
    pr["PR"] --> ci["GitHub Actions CI"]
    ci --> mq["머지 큐 병합"]
    mq --> push["main CI → ECR push<br/>(OIDC, 태그 = 커밋 SHA)"]
    push --> detect["Jenkins: 2분마다 ECR 최신 digest 감지"]
    detect --> deploy["SSM Run Command로 백엔드 EC2에 배포"]
    deploy --> verify{"백엔드 안에서 /ready 확인"}
    verify -- "통과" --> ok["deploy/dev success"]
    deploy -- "배포 실패" --> rb{"직전 이미지로 자동 롤백"}
    verify -- "실패" --> rb
    rb -- "롤백 성공" --> fail["deploy/dev failure"]
    rb -- "롤백도 실패" --> err["deploy/dev error<br/>+ GitHub 이슈 생성"]
```

- 서버 접속과 배포는 SSH가 아니라 **AWS SSM**(Session Manager / Run Command)으로 합니다. 두 EC2 모두 SSH(22)를 열지 않습니다.
- 웹 화면(Flutter Web)은 모노레포 워크플로가 S3에 올리고, **CloudFront** 한 주소에서 화면(S3)과 API(`/v1/*` → 백엔드 EC2, VPC 오리진)를 함께 제공합니다.

## 주요 파일

| 경로 | 역할 |
| --- | --- |
| `bootstrap/`, `backend.tf` | Terraform 상태를 보관할 S3 환경과 원격 저장소 연결 설정 |
| `versions.tf`, `providers.tf` | Terraform·AWS 프로바이더 버전과 리전 설정 |
| `network.tf` | VPC, 퍼블릭 서브넷 2개·프라이빗 서브넷 2개 (NAT Gateway 없음) |
| `security_groups.tf` | 백엔드 8080 직접 접속은 허용한 IP만, Jenkins는 들어오는 규칙 없음 |
| `iam.tf` | 백엔드·Jenkins EC2 역할 (SSM, ECR pull, 배포 권한) |
| `github_oidc.tf` | GitHub Actions OIDC 역할: ECR push, 웹 배포(S3·CloudFront) |
| `ecr.tf` | 백엔드 이미지 저장소와 정리 정책 (태그 이미지 최근 20개, 태그 없는 이미지 7일) |
| `ec2.tf` | 백엔드 EC2(+ 고정 IP)와 Jenkins EC2, 둘 다 `t3.small` |
| `scripts/backend-init.sh`, `scripts/jenkins-init.sh` | 각 EC2 첫 부팅 초기화 (스왑 2GB, Docker·Jenkins 설치 등) |
| `cloudfront.tf` | 웹 S3 버킷, CloudFront 배포, VPC 오리진, CloudFront → 백엔드 8080 허용 규칙 |
| `logs.tf` | 백엔드 CloudWatch 로그 그룹(7일 보관)과 쓰기 권한 |
| `alerts.tf` | 백엔드 5xx 응답 이메일 알림 (SNS, 5분 동안 1건 이상) |
| `dashboard.tf` | 시연용 CloudWatch 대시보드 `cooking-ai-dev` |
| `budget.tf` | 월 예산 알림 (실제 비용 50% 초과, 월말 예측 100% 초과, 크레딧 제외) |
| `variables.tf`, `terraform.tfvars.example` | 입력 변수 정의와 로컬 설정 예시 |
| `jenkins/Jenkinsfile` | 배포 파이프라인 (Detect → Deploy → Verify, 실패 시 롤백) |
| `jenkins/run-on-backend.sh` | 백엔드 EC2에 SSM Run Command로 스크립트를 보내고 결과를 받음 (잠금으로 배포·롤백 직렬화) |
| `jenkins/backend-deploy.sh`, `jenkins/backend-rollback.sh` | 백엔드 안에서 실행하는 배포·롤백 스크립트 (SSM에서 비밀값을 읽어 Compose에 전달) |
| `jenkins/github-report.sh` | 배포 결과를 GitHub 커밋 상태로 표시 |

## 비밀값

비밀값은 SSM Parameter Store `/cooking-ai/backend/` 아래 SecureString으로 두고, 배포·롤백 스크립트가 실행할 때 읽어 컨테이너에 전달합니다. 저장소에는 이름만 있습니다.

`DATABASE_URL`, `DEMO_TOKEN_01`, `DEMO_TOKEN_02`, `GEMINI_API_KEY`, `OPENAI_API_KEY`, `YOUTUBE_API_KEY`

DB는 AWS가 아니라 학원 PostgreSQL을 씁니다(RDS 없음).

## 사용법

```powershell
aws login --profile cooking --region ap-southeast-2   # AWS 임시 자격 증명
$env:AWS_PROFILE = "cooking"         # 코드에 프로필을 적지 않으므로 실행하는 쪽에서 지정
terraform init
terraform plan                       # 바뀔 내용을 먼저 확인
terraform apply                      # plan 내용을 확인한 뒤에만
```

- 처음 한 번은 `bootstrap/`에서 상태 보관용 S3 버킷을 먼저 만들어야 루트의 `terraform init`이 원격 상태에 연결됩니다.
- `terraform.tfvars.example`을 복사해 `terraform.tfvars`를 만들고 실제 값을 넣습니다. 예시에 없는 `alert_email`(5xx 알림 받을 주소)도 기본값이 없으므로 함께 넣어야 합니다.
- Jenkins 스크립트는 Jenkins가 이 저장소에서 직접 읽어 실행합니다.

## 구축 현황 (2026-12-09)

- Terraform 인프라, GitHub Actions CI → ECR, Jenkins 자동 배포·롤백, CloudFront 웹 시연 주소(HTTPS)까지 구축되어 실제 배포에 쓰고 있습니다.
- 운영 보강: ECR 정리 정책, 배포·롤백 잠금, 배포 후 학원 PostgreSQL 연결 경고, CloudWatch 로그·5xx 알림·대시보드.
- 남은 일: 실폰 E2E 시험(12/15), 파이프라인 변경 동결(12/16~), 발표(12/22) 뒤 `terraform destroy`로 정리.

## 하지 않는 것

- NAT Gateway, ALB, RDS를 만들지 않습니다(비용).
- Jenkins 8080과 SSH 22를 인터넷에 열지 않습니다.
- `terraform.tfvars`, Terraform 상태 파일, AWS 자격 증명, 계정 번호, 서버 IP는 Git에 올리지 않습니다.
