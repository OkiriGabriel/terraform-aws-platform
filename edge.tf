# ============================================
# EDGE: ALB, TLS CERTIFICATE, DNS, WAF  (created when "ecs" is in stack)
# ============================================

locals {
  services = local.has.ecs ? var.services : {}

  # Routing: specific paths/hosts get rules in key order; a "/*"-only service becomes the catch-all.
  # NOTE: compare elements, not `== ["/*"]` (a list never equals a tuple literal in Terraform).
  is_catch_all       = { for k, s in local.services : k => length(s.path_patterns) == 1 && s.path_patterns[0] == "/*" && length(s.host_headers) == 0 }
  catch_all_services = [for k, c in local.is_catch_all : k if c]
  default_service    = length(local.catch_all_services) > 0 ? local.catch_all_services[0] : null
  routed_services    = [for k in sort(keys(local.services)) : k if !local.is_catch_all[k]]
}

# --------------------------------------------
# Certificate (issued + DNS-validated when domain.zone_id is given)
# --------------------------------------------
resource "aws_acm_certificate" "alb" {
  count             = local.has.ecs && local.issue_certificate ? 1 : 0
  domain_name       = var.domain.name
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = local.tags
}

resource "aws_route53_record" "cert_validation" {
  # Keyed by the (known) domain name so plans never depend on values ACM only returns after creation.
  for_each = local.has.ecs && local.issue_certificate ? toset([var.domain.name]) : toset([])

  zone_id         = var.domain.zone_id
  name            = one([for o in aws_acm_certificate.alb[0].domain_validation_options : o.resource_record_name if o.domain_name == each.key])
  type            = one([for o in aws_acm_certificate.alb[0].domain_validation_options : o.resource_record_type if o.domain_name == each.key])
  records         = [one([for o in aws_acm_certificate.alb[0].domain_validation_options : o.resource_record_value if o.domain_name == each.key])]
  ttl             = 300
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "alb" {
  count                   = local.has.ecs && local.issue_certificate ? 1 : 0
  certificate_arn         = aws_acm_certificate.alb[0].arn
  validation_record_fqdns = [for r in aws_route53_record.cert_validation : r.fqdn]
}

resource "aws_route53_record" "alb" {
  count   = local.has.ecs && try(var.domain.zone_id, null) != null ? 1 : 0
  zone_id = var.domain.zone_id
  name    = var.domain.name
  type    = "A"

  alias {
    name                   = aws_lb.main[0].dns_name
    zone_id                = aws_lb.main[0].zone_id
    evaluate_target_health = true
  }
}

# --------------------------------------------
# Load balancer
# --------------------------------------------
resource "aws_lb" "main" {
  count              = local.has.ecs ? 1 : 0
  name               = "${local.prefix}-alb"
  load_balancer_type = "application"
  internal           = false
  security_groups    = [module.security_groups.alb_security_group_id]
  subnets            = module.vpc.public_subnet_ids

  enable_deletion_protection = local.s.alb_deletion_protect
  drop_invalid_header_fields = true
  idle_timeout               = 60

  dynamic "access_logs" {
    for_each = local.alb_logs ? [1] : []
    content {
      bucket  = aws_s3_bucket.alb_logs[0].id
      prefix  = "alb"
      enabled = true
    }
  }

  tags = merge(local.tags, { Name = "${local.prefix}-alb" })

  depends_on = [aws_s3_bucket_policy.alb_logs]
}

# --------------------------------------------
# ALB access logs (profile setting alb_access_logs: on in production / regulated)
# --------------------------------------------
locals {
  alb_logs        = local.has.ecs && local.s.alb_access_logs
  alb_logs_bucket = "${local.prefix}-alb-logs-${local.account_id}"

  # Regions launched before August 2022 deliver ALB logs from a regional Elastic Load Balancing account;
  # newer regions use the log-delivery service principal. The policy includes whichever applies.
  elb_account_regions = [
    "us-east-1", "us-east-2", "us-west-1", "us-west-2", "af-south-1", "ap-east-1", "ap-south-1", "ap-northeast-1",
    "ap-northeast-2", "ap-northeast-3", "ap-southeast-1", "ap-southeast-2", "ap-southeast-3", "ca-central-1",
    "eu-central-1", "eu-west-1", "eu-west-2", "eu-west-3", "eu-south-1", "eu-north-1", "me-south-1", "sa-east-1",
    "us-gov-west-1", "us-gov-east-1", "cn-north-1", "cn-northwest-1",
  ]
  alb_logs_legacy = local.alb_logs && contains(local.elb_account_regions, local.region)
}

data "aws_elb_service_account" "this" {
  count = local.alb_logs_legacy ? 1 : 0
}

resource "aws_s3_bucket" "alb_logs" {
  # checkov:skip=CKV_AWS_145: ALB access log delivery supports SSE-S3 only
  # checkov:skip=CKV_AWS_18: this is the log destination; logging it into itself loops
  count         = local.alb_logs ? 1 : 0
  bucket        = local.alb_logs_bucket
  force_destroy = !local.s.alb_deletion_protect
  tags          = merge(local.tags, { Purpose = "ALB access logs" })
}

resource "aws_s3_bucket_public_access_block" "alb_logs" {
  count                   = length(aws_s3_bucket.alb_logs)
  bucket                  = aws_s3_bucket.alb_logs[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "alb_logs" {
  count  = length(aws_s3_bucket.alb_logs)
  bucket = aws_s3_bucket.alb_logs[0].id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "alb_logs" {
  count  = length(aws_s3_bucket.alb_logs)
  bucket = aws_s3_bucket.alb_logs[0].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256" # ALB log delivery does not support SSE-KMS
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "alb_logs" {
  count  = length(aws_s3_bucket.alb_logs)
  bucket = aws_s3_bucket.alb_logs[0].id

  rule {
    id     = "expire-access-logs"
    status = "Enabled"
    filter {}
    expiration {
      days = local.s.log_retention
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

resource "aws_s3_bucket_policy" "alb_logs" {
  count  = length(aws_s3_bucket.alb_logs)
  bucket = aws_s3_bucket.alb_logs[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid       = "DenyInsecureTransport"
          Effect    = "Deny"
          Principal = "*"
          Action    = "s3:*"
          Resource  = [aws_s3_bucket.alb_logs[0].arn, "${aws_s3_bucket.alb_logs[0].arn}/*"]
          Condition = { Bool = { "aws:SecureTransport" = "false" } }
        },
        {
          Sid       = "AlbLogDeliveryServicePrincipal"
          Effect    = "Allow"
          Principal = { Service = "logdelivery.elasticloadbalancing.amazonaws.com" }
          Action    = "s3:PutObject"
          Resource  = "${aws_s3_bucket.alb_logs[0].arn}/alb/AWSLogs/${local.account_id}/*"
        }
      ],
      [for x in [{
        Sid       = "AlbLogDeliveryRegionalAccount"
        Effect    = "Allow"
        Principal = { AWS = try(data.aws_elb_service_account.this[0].arn, "") }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.alb_logs[0].arn}/alb/AWSLogs/${local.account_id}/*"
      }] : x if local.alb_logs_legacy]
    )
  })

  depends_on = [aws_s3_bucket_public_access_block.alb_logs, aws_s3_bucket_ownership_controls.alb_logs]
}

resource "aws_lb_target_group" "service" {
  for_each = local.services

  name                 = substr("${local.prefix}-${each.key}", 0, 32)
  port                 = each.value.port
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = module.vpc.vpc_id
  deregistration_delay = 30

  health_check {
    enabled             = true
    path                = each.value.health_check_path
    matcher             = "200-399"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = merge(local.tags, { Service = each.key })
}

# HTTP: redirect to HTTPS when a certificate exists, otherwise serve (starter without a domain).
resource "aws_lb_listener" "http" {
  count             = local.has.ecs ? 1 : 0
  load_balancer_arn = aws_lb.main[0].arn
  port              = 80
  protocol          = "HTTP"

  dynamic "default_action" {
    for_each = local.https ? [1] : []
    content {
      type = "redirect"
      redirect {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
  }

  dynamic "default_action" {
    for_each = local.https ? [] : [1]
    content {
      type             = local.default_service != null ? "forward" : "fixed-response"
      target_group_arn = local.default_service != null ? aws_lb_target_group.service[local.default_service].arn : null

      dynamic "fixed_response" {
        for_each = local.default_service == null ? [1] : []
        content {
          content_type = "text/plain"
          message_body = "Not found"
          status_code  = "404"
        }
      }
    }
  }
}

resource "aws_lb_listener" "https" {
  count             = local.has.ecs && local.https ? 1 : 0
  load_balancer_arn = aws_lb.main[0].arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = local.certificate_arn

  default_action {
    type             = local.default_service != null ? "forward" : "fixed-response"
    target_group_arn = local.default_service != null ? aws_lb_target_group.service[local.default_service].arn : null

    dynamic "fixed_response" {
      for_each = local.default_service == null ? [1] : []
      content {
        content_type = "text/plain"
        message_body = "Not found"
        status_code  = "404"
      }
    }
  }
}

resource "aws_lb_listener_rule" "service" {
  for_each = { for i, k in local.routed_services : k => i }

  listener_arn = local.https ? aws_lb_listener.https[0].arn : aws_lb_listener.http[0].arn
  priority     = 100 + each.value * 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.service[each.key].arn
  }

  dynamic "condition" {
    for_each = !(length(local.services[each.key].path_patterns) == 1 && local.services[each.key].path_patterns[0] == "/*") ? [1] : []
    content {
      path_pattern {
        values = local.services[each.key].path_patterns
      }
    }
  }

  dynamic "condition" {
    for_each = length(local.services[each.key].host_headers) > 0 ? [1] : []
    content {
      host_header {
        values = local.services[each.key].host_headers
      }
    }
  }
}

# --------------------------------------------
# WAF
# --------------------------------------------
locals {
  waf_enabled = local.has.ecs && local.s.waf

  waf_managed_rule_groups = [
    "AWSManagedRulesAmazonIpReputationList",
    "AWSManagedRulesCommonRuleSet",
    "AWSManagedRulesKnownBadInputsRuleSet",
    "AWSManagedRulesSQLiRuleSet",
  ]
}

resource "aws_wafv2_web_acl" "main" {
  count = local.waf_enabled ? 1 : 0
  name  = "${local.prefix}-waf"
  scope = "REGIONAL"

  default_action {
    allow {}
  }

  rule {
    name     = "rate-limit-per-ip"
    priority = 1

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = local.s.waf_rate_limit
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "rate-limit-per-ip"
      sampled_requests_enabled   = true
    }
  }

  dynamic "rule" {
    for_each = length(local.s.waf_blocked_countries) > 0 ? [1] : []
    content {
      name     = "geo-block"
      priority = 2

      action {
        block {}
      }

      statement {
        geo_match_statement {
          country_codes = local.s.waf_blocked_countries
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "geo-block"
        sampled_requests_enabled   = true
      }
    }
  }

  dynamic "rule" {
    for_each = { for i, n in local.waf_managed_rule_groups : n => i }
    content {
      name     = rule.key
      priority = 10 + rule.value

      override_action {
        none {}
      }

      statement {
        managed_rule_group_statement {
          name        = rule.key
          vendor_name = "AWS"
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = rule.key
        sampled_requests_enabled   = true
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.prefix}-waf"
    sampled_requests_enabled   = true
  }

  tags = local.tags
}

resource "aws_wafv2_web_acl_association" "alb" {
  count        = local.waf_enabled ? 1 : 0
  resource_arn = aws_lb.main[0].arn
  web_acl_arn  = aws_wafv2_web_acl.main[0].arn
}

# WAF log group names must start with "aws-waf-logs-".
resource "aws_cloudwatch_log_group" "waf" {
  count             = local.waf_enabled ? 1 : 0
  name              = "aws-waf-logs-${local.prefix}"
  retention_in_days = local.s.log_retention
  kms_key_id        = local.kms_key_arn
  tags              = local.tags
}

resource "aws_wafv2_web_acl_logging_configuration" "main" {
  count                   = local.waf_enabled ? 1 : 0
  resource_arn            = aws_wafv2_web_acl.main[0].arn
  log_destination_configs = [aws_cloudwatch_log_group.waf[0].arn]

  redacted_fields {
    single_header {
      name = "authorization"
    }
  }

  redacted_fields {
    single_header {
      name = "cookie"
    }
  }
}
