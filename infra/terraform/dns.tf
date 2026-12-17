# DNS lives in Cloudflare (proxied = WAF + DDoS + CDN for the cached public pages). The .kz domain is bought at a
# KZ registrar (PS.kz / Hoster.kz) and its NS records point to the Cloudflare zone.
locals {
  hosts = var.cloudflare_zone_id == "" ? {} : {
    "@"       = true # prod web: silteme.kz
    "api"     = true # prod API
    "dev"     = true # dev web (orchestrator previews)
    "api.dev" = true
    "obs"     = false # Grafana: DNS-only, protected by auth in the observability stack (#30)
  }
}

resource "cloudflare_dns_record" "app" {
  for_each = local.hosts
  zone_id  = var.cloudflare_zone_id
  name     = each.key == "@" ? var.domain : "${each.key}.${var.domain}"
  type     = "CNAME"
  content  = data.aws_lb.ingress.dns_name
  proxied  = each.value
  ttl      = 1 # automatic
}

# Email authentication for Resend (transactional mail from no-reply@<domain>).
# DKIM values come from the Resend dashboard and are added as variables when the domain is verified.
resource "cloudflare_dns_record" "spf" {
  count   = var.cloudflare_zone_id == "" ? 0 : 1
  zone_id = var.cloudflare_zone_id
  name    = "send.${var.domain}"
  type    = "TXT"
  content = "\"v=spf1 include:amazonses.com ~all\""
  ttl     = 1
}

resource "cloudflare_dns_record" "dmarc" {
  count   = var.cloudflare_zone_id == "" ? 0 : 1
  zone_id = var.cloudflare_zone_id
  name    = "_dmarc.${var.domain}"
  type    = "TXT"
  content = "\"v=DMARC1; p=quarantine; rua=mailto:${var.acme_email}\""
  ttl     = 1
}
