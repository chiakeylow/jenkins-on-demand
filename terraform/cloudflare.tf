# https://<jenkins_hostname> -> Cloudflare login -> Worker -> Tunnel -> Jenkins
# The Worker starts the server when it is off.

data "cloudflare_zone" "this" {
  filter = { name = var.cloudflare_zone }
}

locals {
  account_id = data.cloudflare_zone.this.account.id
  zone_id    = data.cloudflare_zone.this.id
}

# --- Login: only these emails can pass ---

resource "cloudflare_zero_trust_access_policy" "owner" {
  account_id = local.account_id
  name       = "${var.name}-allowed-emails"
  decision   = "allow"
  include    = [for e in var.allowed_emails : { email = { email = e } }]
}

resource "cloudflare_zero_trust_access_application" "jenkins" {
  account_id       = local.account_id
  name             = var.name
  type             = "self_hosted"
  domain           = var.jenkins_hostname
  session_duration = "24h"

  policies = [{
    id         = cloudflare_zero_trust_access_policy.owner.id
    precedence = 1
  }]
}

# --- Tunnel: the server connects out, so no port is open ---

resource "cloudflare_zero_trust_tunnel_cloudflared" "jenkins" {
  account_id = local.account_id
  name       = var.name
  config_src = "cloudflare"
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "jenkins" {
  account_id = local.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.jenkins.id

  config = {
    ingress = [
      {
        hostname = var.jenkins_hostname
        service  = "http://127.0.0.1:8080"
      },
      {
        service = "http_status:404"
      },
    ]
  }
}

data "cloudflare_zero_trust_tunnel_cloudflared_token" "jenkins" {
  account_id = local.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.jenkins.id
}

resource "aws_ssm_parameter" "tunnel_token" {
  name  = "/${var.name}/tunnel_token"
  type  = "SecureString"
  value = data.cloudflare_zero_trust_tunnel_cloudflared_token.jenkins.token
}

# --- Worker: shows "Jenkins is starting" and wakes the server ---

resource "random_password" "wake" {
  length  = 40
  special = false
}

resource "cloudflare_workers_script" "wake" {
  account_id         = local.account_id
  script_name        = "${var.name}-wake"
  main_module        = "worker.js"
  content            = file("${path.module}/../src/worker/worker.js")
  compatibility_date = "2026-01-01"

  bindings = [
    {
      name = "HOSTNAME"
      type = "plain_text"
      text = var.jenkins_hostname
    },
    {
      name = "WAKE_URL"
      type = "plain_text"
      text = "${aws_apigatewayv2_api.webhook.api_endpoint}/wake"
    },
    {
      name = "WAKE_SECRET"
      type = "secret_text"
      text = random_password.wake.result
    },
  ]
}

resource "cloudflare_workers_route" "wake" {
  zone_id = local.zone_id
  pattern = "${var.jenkins_hostname}/*"
  script  = cloudflare_workers_script.wake.script_name
}

# Created last, so the address is never public without the login.
resource "cloudflare_dns_record" "jenkins" {
  zone_id = local.zone_id
  name    = var.jenkins_hostname
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.jenkins.id}.cfargotunnel.com"
  proxied = true
  ttl     = 1

  depends_on = [
    cloudflare_zero_trust_access_application.jenkins,
    cloudflare_workers_route.wake,
  ]
}
