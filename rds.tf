# ===== H24 RDS PostgreSQL: 학원 DB 대체 (12/14 대기 DB, 12/15 주 DB 전환) =====

# 마스터 비밀번호 SSM에서 실행 중에만 읽고 (ephemeral), 쓰기 전용 인자로 넘겨 state에 남기지 않음
ephemeral "aws_ssm_parameter" "rds_master" {
  arn             = "arn:aws:ssm:ap-southeast-2:${data.aws_caller_identity.current.account_id}:parameter/cooking-ai/rds/master-password"
  with_decryption = true
}

# 서브넷 그룹: 프라이빗 서브넷 2개(가용 영역 2a·2b, 인터넷 경로 없음)
resource "aws_db_subnet_group" "main" {
  name       = "cooking-ai-db"
  subnet_ids = [aws_subnet.private_a.id, aws_subnet.private_b.id]
  tags       = { Name = "cooking-ai-db" }
}

resource "aws_db_instance" "main" {
  identifier     = "cooking-ai-db"
  engine         = "postgres"
  engine_version = "16.16" # pgvector 0.8 포함, 고정
  instance_class = "db.t4g.micro"

  db_name             = "oneshotcook"
  username            = "oneshot_admin"
  password_wo         = ephemeral.aws_ssm_parameter.rds_master.value
  password_wo_version = 1 # 비밀번호를 바꿀 때 SSM 값을 바꾸고 이 숫자를 올림

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false
  multi_az               = false

  backup_retention_period    = 1     # 자동 백업 1일 (DB 크기 이하 무료)
  auto_minor_version_upgrade = false # 발표 전 정비 창 재시작 방지
  apply_immediately          = true  # 동결(12/16) 전 변경은 바로 반영

  # 느린 쿼리·DB 부하 그래프 (7일 보관 = 무료, 재시작 없이 켜짐)
  performance_insights_enabled          = true
  performance_insights_retention_period = 7

  deletion_protection       = true # 발표 뒤 정리 때 false로 바꾸고 destroy
  skip_final_snapshot       = false
  final_snapshot_identifier = "cooking-ai-db-final"
}
