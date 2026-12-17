# ── PostgreSQL 16 (RDS Multi-AZ in prod-sized class) + RDS Proxy for connection pooling ──────────
resource "random_password" "db" {
  length  = 32
  special = false
}

resource "aws_security_group" "db" {
  name   = "${var.name}-db"
  vpc_id = module.vpc.vpc_id
  ingress {
    description     = "Postgres from EKS nodes and RDS Proxy"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [module.eks.node_security_group_id]
    self            = true
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [module.vpc.vpc_cidr_block]
  }
}

resource "aws_db_parameter_group" "pg" {
  name   = "${var.name}-pg16"
  family = "postgres16"
  parameter {
    name  = "log_min_duration_statement"
    value = "250" # slow-query log feeds the load-test bottleneck analysis
  }
  parameter {
    name         = "shared_preload_libraries"
    value        = "pg_stat_statements"
    apply_method = "pending-reboot"
  }
}

resource "aws_db_instance" "pg" {
  identifier                   = var.name
  engine                       = "postgres"
  engine_version               = "16"
  instance_class               = var.db_instance_class
  allocated_storage            = 20
  max_allocated_storage        = 100
  storage_type                 = "gp3"
  storage_encrypted            = true
  db_name                      = "silteme"
  username                     = "silteme"
  password                     = random_password.db.result
  db_subnet_group_name         = module.vpc.database_subnet_group_name
  vpc_security_group_ids       = [aws_security_group.db.id]
  parameter_group_name         = aws_db_parameter_group.pg.name
  multi_az                     = false # flip to true for prod after the load tests (doubles cost)
  backup_retention_period      = 7     # automated daily backups; restore drill in docs/infra/backup-restore-drill.md
  backup_window                = "20:00-21:00"
  copy_tags_to_snapshot        = true
  deletion_protection          = true
  skip_final_snapshot          = false
  final_snapshot_identifier    = "${var.name}-final"
  performance_insights_enabled = true
  apply_immediately            = true
}

resource "aws_secretsmanager_secret" "db" {
  name = "${var.name}/rds/master"
}

resource "aws_secretsmanager_secret_version" "db" {
  secret_id     = aws_secretsmanager_secret.db.id
  secret_string = jsonencode({ username = aws_db_instance.pg.username, password = random_password.db.result })
}

resource "aws_iam_role" "rds_proxy" {
  name = "${var.name}-rds-proxy"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "rds.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy" "rds_proxy" {
  role = aws_iam_role.rds_proxy.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = ["secretsmanager:GetSecretValue"], Resource = aws_secretsmanager_secret.db.arn }]
  })
}

resource "aws_db_proxy" "pg" {
  name                   = var.name
  engine_family          = "POSTGRESQL"
  role_arn               = aws_iam_role.rds_proxy.arn
  vpc_subnet_ids         = module.vpc.private_subnets
  vpc_security_group_ids = [aws_security_group.db.id]
  require_tls            = true
  idle_client_timeout    = 1800
  auth {
    auth_scheme = "SECRETS"
    iam_auth    = "DISABLED"
    secret_arn  = aws_secretsmanager_secret.db.arn
  }
}

resource "aws_db_proxy_default_target_group" "pg" {
  db_proxy_name = aws_db_proxy.pg.name
  connection_pool_config {
    max_connections_percent      = 90
    max_idle_connections_percent = 30
    connection_borrow_timeout    = 10
  }
}

resource "aws_db_proxy_target" "pg" {
  db_proxy_name          = aws_db_proxy.pg.name
  target_group_name      = aws_db_proxy_default_target_group.pg.name
  db_instance_identifier = aws_db_instance.pg.identifier
}

# ── Redis (ElastiCache): page cache, rate limits, BullMQ ─────────────────────────────────────────
resource "aws_security_group" "redis" {
  name   = "${var.name}-redis"
  vpc_id = module.vpc.vpc_id
  ingress {
    from_port       = 6379
    to_port         = 6379
    protocol        = "tcp"
    security_groups = [module.eks.node_security_group_id]
  }
}

resource "aws_elasticache_subnet_group" "redis" {
  name       = "${var.name}-redis"
  subnet_ids = module.vpc.private_subnets
}

resource "aws_elasticache_replication_group" "redis" {
  replication_group_id       = var.name
  description                = "Silteme cache + BullMQ"
  engine                     = "redis"
  engine_version             = "7.1"
  node_type                  = var.redis_node_type
  num_cache_clusters         = 1
  parameter_group_name       = "default.redis7"
  subnet_group_name          = aws_elasticache_subnet_group.redis.name
  security_group_ids         = [aws_security_group.redis.id]
  at_rest_encryption_enabled = true
  transit_encryption_enabled = true
  snapshot_retention_limit   = 1
}

# ── Object storage: avatars, product photos, digital files (presigned uploads) ─────────────────
resource "aws_s3_bucket" "uploads" {
  for_each = toset(var.environments)
  bucket   = "${var.name}-${each.key}-uploads"
}

resource "aws_s3_bucket_public_access_block" "uploads" {
  for_each                = aws_s3_bucket.uploads
  bucket                  = each.value.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "uploads" {
  for_each = aws_s3_bucket.uploads
  bucket   = each.value.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_cors_configuration" "uploads" {
  for_each = aws_s3_bucket.uploads
  bucket   = each.value.id
  cors_rule {
    allowed_methods = ["PUT", "GET"]
    allowed_origins = each.key == "prod" ? ["https://${var.domain}"] : ["https://dev.${var.domain}", "http://localhost:3000"]
    allowed_headers = ["*"]
    max_age_seconds = 3600
  }
}

# ── App secrets per environment (External Secrets syncs them into Kubernetes) ──────────────────
# Terraform writes the infra-derived values; API keys are set once by a human in the console/CLI
# and never pass through Terraform state (ignore_changes keeps them).
resource "random_password" "app" {
  for_each = toset(flatten([for e in var.environments : [for k in ["JWT_SECRET", "TELEGRAM_WEBHOOK_SECRET", "WEB_REVALIDATE_SECRET"] : "${e}/${k}"]]))
  length   = 48
  special  = false
}

resource "random_bytes" "pii_key" {
  for_each = toset(var.environments)
  length   = 32
}

resource "aws_secretsmanager_secret" "app" {
  for_each = toset(var.environments)
  name     = "${var.name}/${each.key}/app"
}

resource "aws_secretsmanager_secret_version" "app" {
  for_each  = toset(var.environments)
  secret_id = aws_secretsmanager_secret.app[each.key].id
  secret_string = jsonencode({
    DATABASE_URL            = "postgres://${aws_db_instance.pg.username}:${random_password.db.result}@${aws_db_proxy.pg.endpoint}:5432/${each.key == "prod" ? "silteme" : "silteme_${each.key}"}?sslmode=require"
    REDIS_URL               = "rediss://${aws_elasticache_replication_group.redis.primary_endpoint_address}:6379/${each.key == "prod" ? 0 : 1}"
    JWT_SECRET              = random_password.app["${each.key}/JWT_SECRET"].result
    TELEGRAM_WEBHOOK_SECRET = random_password.app["${each.key}/TELEGRAM_WEBHOOK_SECRET"].result
    WEB_REVALIDATE_SECRET   = random_password.app["${each.key}/WEB_REVALIDATE_SECRET"].result
    PII_ENC_KEY             = random_bytes.pii_key[each.key].base64
    STRIPE_SECRET_KEY       = "set-me"
    STRIPE_WEBHOOK_SECRET   = "set-me"
    TELEGRAM_BOT_TOKEN      = "set-me"
    RESEND_API_KEY          = "set-me"
    GEMINI_API_KEY          = "set-me"
  })
  lifecycle {
    ignore_changes = [secret_string] # humans rotate API keys in Secrets Manager; Terraform seeds once
  }
}
