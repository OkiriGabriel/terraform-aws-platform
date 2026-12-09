variable "name" {
  description = "Name prefix"
  type        = string
}

variable "vpc_id" {
  description = "VPC ID"
  type        = string
}

variable "subnet_ids" {
  description = "Private subnets"
  type        = list(string)
}

variable "allowed_security_groups" {
  description = "Map of static label => security group ID allowed to connect"
  type        = map(string)
  default     = {}
}

variable "node_type" {
  description = "Node type"
  type        = string
  default     = "cache.t4g.micro"
}

variable "num_nodes" {
  description = "Number of nodes (>1 enables Multi-AZ automatic failover)"
  type        = number
  default     = 1
}

variable "engine" {
  description = "redis or valkey (Redis-compatible, lower price)"
  type        = string
  default     = "redis"

  validation {
    condition     = contains(["redis", "valkey"], var.engine)
    error_message = "engine must be redis or valkey."
  }
}

variable "auth_mode" {
  description = "token: AUTH token in Secrets Manager (also in state). iam: ElastiCache users authenticated with IAM, no password anywhere."
  type        = string
  default     = "token"

  validation {
    condition     = contains(["token", "iam"], var.auth_mode)
    error_message = "auth_mode must be token or iam."
  }
}

variable "engine_version" {
  description = "Engine version (null = 7.1 for redis, 8.0 for valkey)"
  type        = string
  default     = null
}

variable "parameter_group_name" {
  description = "Parameter group (null = the engine's default: default.redis7 / default.valkey8)"
  type        = string
  default     = null
}

variable "snapshot_retention_days" {
  description = "Daily snapshot retention (0 = off)"
  type        = number
  default     = 0
}

variable "kms_key_arn" {
  description = "Customer-managed KMS key (null = AWS-managed)"
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags"
  type        = map(string)
  default     = {}
}
