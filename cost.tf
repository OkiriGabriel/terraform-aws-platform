# ============================================
# COST ALERTS  (budget = { monthly_usd, anomaly_threshold_usd })
# ============================================
# Both are scoped to the stack's Project tag. AWS only attributes spend to a tag after it is activated as a
# cost allocation tag (Billing console > Cost allocation tags > Project), which summary.next_steps reminds you of.

locals {
  budget_on = var.budget != null && var.alert_email != ""
}

resource "aws_budgets_budget" "monthly" {
  count        = local.budget_on ? 1 : 0
  name         = "${local.prefix}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.budget.monthly_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_filter {
    name   = "TagKeyValue"
    values = [format("user:Project$%s", var.name)]
  }

  dynamic "notification" {
    for_each = [
      { type = "ACTUAL", threshold = 80 },
      { type = "ACTUAL", threshold = 100 },
      { type = "FORECASTED", threshold = 100 },
    ]
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value.threshold
      threshold_type             = "PERCENTAGE"
      notification_type          = notification.value.type
      subscriber_email_addresses = [var.alert_email]
    }
  }

  tags = local.tags
}

resource "aws_ce_anomaly_monitor" "stack" {
  count        = local.budget_on ? 1 : 0
  name         = "${local.prefix}-spend"
  monitor_type = "CUSTOM"

  monitor_specification = jsonencode({
    And            = null
    CostCategories = null
    Dimensions     = null
    Not            = null
    Or             = null
    Tags = {
      Key          = "Project"
      MatchOptions = null
      Values       = [var.name]
    }
  })

  tags = local.tags
}

resource "aws_ce_anomaly_subscription" "stack" {
  count            = local.budget_on ? 1 : 0
  name             = "${local.prefix}-spend-anomalies"
  frequency        = "DAILY"
  monitor_arn_list = [aws_ce_anomaly_monitor.stack[0].arn]

  subscriber {
    type    = "EMAIL"
    address = var.alert_email
  }

  threshold_expression {
    dimension {
      key           = "ANOMALY_TOTAL_IMPACT_ABSOLUTE"
      match_options = ["GREATER_THAN_OR_EQUAL"]
      values        = [tostring(var.budget.anomaly_threshold_usd)]
    }
  }

  tags = local.tags
}
