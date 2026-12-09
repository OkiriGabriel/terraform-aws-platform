output "primary_endpoint" {
  description = "Primary endpoint (TLS on 6379)"
  value       = aws_elasticache_replication_group.redis.primary_endpoint_address
}

output "reader_endpoint" {
  description = "Reader endpoint"
  value       = aws_elasticache_replication_group.redis.reader_endpoint_address
}

output "port" {
  description = "Port"
  value       = 6379
}

output "auth_secret_arn" {
  description = "Secrets Manager ARN holding the AUTH token (null with auth_mode = iam)"
  value       = try(aws_secretsmanager_secret.auth[0].arn, null)
}

output "security_group_id" {
  description = "Redis security group"
  value       = aws_security_group.redis.id
}

output "replication_group_id" {
  description = "Replication group ID"
  value       = aws_elasticache_replication_group.redis.id
}

output "app_user" {
  description = "ElastiCache user apps connect as with IAM auth (null with auth_mode = token)"
  value       = try(aws_elasticache_user.app[0].user_name, null)
}

output "connect_resource_arns" {
  description = "Resources an app role needs elasticache:Connect on (IAM auth)"
  value       = var.auth_mode == "iam" ? [aws_elasticache_replication_group.redis.arn, aws_elasticache_user.app[0].arn] : []
}
