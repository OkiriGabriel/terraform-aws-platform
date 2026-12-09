resource "aws_elasticache_subnet_group" "redis" {
  name       = "${var.name}-redis"
  subnet_ids = var.subnet_ids
  tags       = var.tags
}

resource "aws_security_group" "redis" {
  name        = "${var.name}-redis"
  description = "ElastiCache Redis"
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.name}-redis" })
}

resource "aws_vpc_security_group_ingress_rule" "redis" {
  for_each = var.allowed_security_groups

  security_group_id            = aws_security_group.redis.id
  description                  = "Redis clients"
  ip_protocol                  = "tcp"
  from_port                    = 6379
  to_port                      = 6379
  referenced_security_group_id = each.value
}

# AUTH token: generated here, stored only in Secrets Manager for apps to read.
resource "random_password" "auth" {
  count   = var.auth_mode == "token" ? 1 : 0
  length  = 48
  special = false
}

resource "aws_secretsmanager_secret" "auth" {
  count                   = var.auth_mode == "token" ? 1 : 0
  name_prefix             = "${var.name}-redis-auth-"
  description             = "AUTH token for ${var.name} Redis"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = 7
  tags                    = var.tags
}

resource "aws_secretsmanager_secret_version" "auth" {
  count         = var.auth_mode == "token" ? 1 : 0
  secret_id     = aws_secretsmanager_secret.auth[0].id
  secret_string = random_password.auth[0].result
}

locals {
  engine_version  = coalesce(var.engine_version, var.engine == "valkey" ? "8.0" : "7.1")
  parameter_group = coalesce(var.parameter_group_name, var.engine == "valkey" ? "default.valkey8" : "default.redis7")
}

# Resource name and ID stay "redis" for both engines so switching redis -> valkey is an in-place change.
resource "aws_elasticache_replication_group" "redis" {
  replication_group_id = "${var.name}-redis"
  description          = "${var.name} ${var.engine}"
  engine               = var.engine
  engine_version       = local.engine_version
  node_type            = var.node_type
  num_cache_clusters   = var.num_nodes
  port                 = 6379
  parameter_group_name = local.parameter_group

  subnet_group_name  = aws_elasticache_subnet_group.redis.name
  security_group_ids = [aws_security_group.redis.id]

  automatic_failover_enabled = var.num_nodes > 1
  multi_az_enabled           = var.num_nodes > 1

  at_rest_encryption_enabled = true
  kms_key_id                 = var.kms_key_arn
  transit_encryption_enabled = true
  auth_token                 = var.auth_mode == "token" ? random_password.auth[0].result : null
  user_group_ids             = var.auth_mode == "iam" ? [aws_elasticache_user_group.this[0].user_group_id] : null

  snapshot_retention_limit   = var.snapshot_retention_days
  snapshot_window            = "02:00-03:00"
  maintenance_window         = "sun:05:00-sun:06:00"
  auto_minor_version_upgrade = true
  apply_immediately          = false

  tags = var.tags
}

# --------------------------------------------
# IAM authentication (auth_mode = "iam"): no password exists anywhere.
# The engine's built-in "default" user is switched off; apps connect as the app user with an IAM auth token
# signed by their task role (elasticache:Connect).
# --------------------------------------------
resource "aws_elasticache_user" "default" {
  count         = var.auth_mode == "iam" ? 1 : 0
  user_id       = "${var.name}-default"
  user_name     = "default"
  engine        = var.engine
  access_string = "off -@all"

  authentication_mode {
    type = "no-password-required"
  }

  tags = var.tags
}

resource "aws_elasticache_user" "app" {
  count         = var.auth_mode == "iam" ? 1 : 0
  user_id       = "${var.name}-app" # IAM auth requires user_id == user_name
  user_name     = "${var.name}-app"
  engine        = var.engine
  access_string = "on ~* +@all"

  authentication_mode {
    type = "iam"
  }

  tags = var.tags
}

resource "aws_elasticache_user_group" "this" {
  count         = var.auth_mode == "iam" ? 1 : 0
  user_group_id = "${var.name}-users"
  engine        = var.engine
  user_ids      = [aws_elasticache_user.default[0].user_id, aws_elasticache_user.app[0].user_id]
  tags          = var.tags
}
