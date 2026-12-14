# Primary alarm for Open Indiana Law. GitHub Actions cron is not reliable
# enough to page anyone; see uptime/README.md.
#
# Free-plan limits this file stays inside:
# - check_frequency 180 (the shortest free interval; lower values return 422)
# - email on, SMS and phone calls off
# - no monitor regions (multi-region checks are a paid feature)
# - no ssl_expiration / domain_expiration (SSL and domain expiry alerts are paid)
#
# If terraform apply returns 422 unauthorized_attributes, delete the named
# attribute from this file and apply again. Do not put a token in the config.

locals {
  check_frequency = 180
  request_timeout = 15
}

resource "betterstack_monitor" "website" {
  url                 = "https://openindianalaw.org/"
  monitor_type        = "keyword"
  required_keyword    = "Open Indiana Law"
  pronounceable_name  = "Open Indiana Law website"
  check_frequency     = local.check_frequency
  request_timeout     = local.request_timeout
  confirmation_period = 180
  recovery_period     = 180
  email               = true
  sms                 = false
  call                = false
  verify_ssl          = true
  follow_redirects    = true
  deletion_protection = true
}

resource "betterstack_monitor" "mcp_health" {
  url                 = "https://mcp.openindianalaw.org/health"
  monitor_type        = "keyword"
  required_keyword    = "\"ok\":true"
  pronounceable_name  = "Open Indiana Law MCP health"
  check_frequency     = local.check_frequency
  request_timeout     = local.request_timeout
  confirmation_period = 180
  recovery_period     = 180
  email               = true
  sms                 = false
  call                = false
  verify_ssl          = true
  follow_redirects    = true
  deletion_protection = true
}

# /healthz was not deployed on 2026-12-14 (HTTP 404, body "Not Found").
# Keep this monitor paused until `curl -fsS https://mcp.openindianalaw.org/healthz`
# returns HTTP 200, then set paused = false and apply. The GitHub deep check
# already calls /healthz and falls back to /health while this stays paused.
resource "betterstack_monitor" "mcp_readiness" {
  url                 = "https://mcp.openindianalaw.org/healthz"
  monitor_type        = "status"
  pronounceable_name  = "Open Indiana Law MCP readiness"
  paused              = true
  check_frequency     = local.check_frequency
  request_timeout     = local.request_timeout
  confirmation_period = 180
  recovery_period     = 180
  email               = true
  sms                 = false
  call                = false
  verify_ssl          = true
  follow_redirects    = true
  deletion_protection = true
}
