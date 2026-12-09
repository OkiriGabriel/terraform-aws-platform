# Changelog

## 1.2.0

All additions are opt-in or keep existing behaviour, except ALB access logs (see below).
- **`direct-connect` stack option** (#9): Direct Connect gateway attached to the Transit Gateway, the VPN's
  virtual private gateway, or one created here; outputs say which virtual interface to order.
- **ALB access logs to S3** (#10): on by default in `production` and `regulated` (`overrides.alb_access_logs`).
  Existing production and regulated stacks gain a log bucket on their next apply.
- **Redis / Valkey IAM authentication** (#11): `overrides.redis_auth = "iam"` removes the AUTH token from
  Terraform state; services connect as `REDIS_USER` with their task role. Default stays `token`.
- **Valkey cache engine** (#12): `overrides.cache_engine = "valkey"`, about 20% cheaper; switching from Redis is
  an in-place change.
- **Budget and cost-anomaly alerts** (#13): `budget = { monthly_usd, anomaly_threshold_usd }` emails
  `alert_email` at 80% / 100% of spend, on forecast overrun, and on unusual spend for the stack's Project tag.

## 1.1.0

- **`hybrid-dns` stack option** (#8): Route 53 Resolver forwarding of on-prem domains to your DNS servers, and an
  optional inbound endpoint so your DNS servers can resolve AWS private names.

## 1.0.2

- README tables left-aligned on the Registry.

## 1.0.1

- Registry layout (`main.tf`), Registry source in docs and examples.

## 1.0.0

- First release: profiles, stack components, auto-wired services, guardrails, account security baseline,
  organization SCP packs, examples and tests.
