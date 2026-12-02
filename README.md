# cooking-ai-infra

LG AX 실전 프로젝트 팀 오맡기세(5MAKASE)의 **원샷원쿡** 서비스를 위한 AWS 인프라 저장소입니다. Terraform으로 시드니 리전(`ap-southeast-2`)의 인프라를 관리합니다.

## 앱 저장소와의 관계

앱 코드와 CI 워크플로는 팀 저장소 `one-shot-one-cook`에 있습니다. 이 저장소는 GitHub Actions가 OIDC로 AWS 임시 자격증명을 받는 데 필요한 인증 설정과, 빌드한 컨테이너 이미지를 보관할 Amazon ECR 저장소를 정의합니다.

## 주요 파일

| 경로 | 역할 |
| --- | --- |
| `bootstrap/`, `backend.tf` | Terraform 상태를 보관할 S3 환경과 원격 저장소 연결 설정 |
| `network.tf`, `security_groups.tf` | 네트워크 구성과 트래픽 허용 규칙 |
| `iam.tf`, `github_oidc.tf` | AWS 접근 권한과 GitHub Actions의 역할 인증 설정 |
| `ecr.tf` | 컨테이너 이미지 저장소 |
| `ec2.tf`, `scripts/backend-init.sh` | 백엔드 EC2 인스턴스와 첫 부팅 시 실행할 초기화 스크립트 |
| `budget.tf` | AWS 예산 알림 설정 |
| `variables.tf`, `terraform.tfvars.example` | 입력 변수 정의와 로컬 설정 예시 |

## 구축 현황

2026-12-03 구축 기록 기준으로 GitHub Actions가 OIDC로 인증해 첫 이미지를 ECR에 푸시했습니다. 백엔드 EC2는 코드와 초기화 스크립트 검토를 마쳤으며, 이 시점에는 인스턴스 생성 전입니다.

실제 설정값을 담은 `terraform.tfvars`, Terraform 상태 파일, AWS 자격증명은 Git에 올리지 않습니다.
