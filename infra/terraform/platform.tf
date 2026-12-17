# Cluster add-ons. Versions pinned; bump through a labeled issue + PR like any other change.

# Cloudflare egress ranges: the ingress trusts CF-Connecting-IP only from these, so per-IP rate limits
# see the real visitor IP (https://www.cloudflare.com/ips/).
locals {
  cloudflare_cidrs = [
    "173.245.48.0/20", "103.21.244.0/22", "103.22.200.0/22", "103.31.4.0/22", "141.101.64.0/18",
    "108.162.192.0/18", "190.93.240.0/20", "188.114.96.0/20", "197.234.240.0/22", "198.41.128.0/17",
    "162.158.0.0/15", "104.16.0.0/13", "104.24.0.0/14", "172.64.0.0/13", "131.0.72.0/22",
  ]
}

resource "helm_release" "ingress_nginx" {
  name             = "ingress-nginx"
  namespace        = "ingress-nginx"
  create_namespace = true
  repository       = "https://kubernetes.github.io/ingress-nginx"
  chart            = "ingress-nginx"
  version          = "4.15.1"
  wait             = true

  values = [yamlencode({
    controller = {
      replicaCount = 2
      service = {
        annotations = {
          "service.beta.kubernetes.io/aws-load-balancer-type"                              = "nlb"
          "service.beta.kubernetes.io/aws-load-balancer-cross-zone-load-balancing-enabled" = "true"
        }
      }
      config = {
        "ssl-protocols"                     = "TLSv1.2 TLSv1.3"
        "hsts"                              = "true"
        "hsts-max-age"                      = "31536000"
        "hsts-include-subdomains"           = "true"
        "hsts-preload"                      = "true"
        "ssl-redirect"                      = "true"
        "use-gzip"                          = "true"
        "enable-brotli"                     = "true"
        "use-forwarded-headers"             = "true"
        "forwarded-for-header"              = "CF-Connecting-IP"
        "proxy-real-ip-cidr"                = join(",", local.cloudflare_cidrs)
        "allow-snippet-annotations"         = "false"
        "server-tokens"                     = "false"
        "proxy-body-size"                   = "2m"
        "limit-req-status-code"             = "429"
        "limit-conn-status-code"            = "429"
        "enable-opentelemetry"              = "true" # traceparent starts at the edge → API → DB/Redis/external APIs
        "otlp-collector-host"               = "otel-collector.observability"
        "otlp-collector-port"               = "4317"
        "opentelemetry-trust-incoming-span" = "true"
        "otel-service-name"                 = "ingress-nginx"
      }
      addHeaders = {
        "X-Content-Type-Options"  = "nosniff"
        "X-Frame-Options"         = "DENY"
        "Referrer-Policy"         = "strict-origin-when-cross-origin"
        "Content-Security-Policy" = "frame-ancestors 'none'"
      }
      metrics             = { enabled = true }
      resources           = { requests = { cpu = "100m", memory = "128Mi" } }
      autoscaling         = { enabled = true, minReplicas = 2, maxReplicas = 6, targetCPUUtilizationPercentage = 70 }
      podDisruptionBudget = { enabled = true, minAvailable = 1 }
    }
  })]
}

resource "helm_release" "cert_manager" {
  name             = "cert-manager"
  namespace        = "cert-manager"
  create_namespace = true
  repository       = "https://charts.jetstack.io"
  chart            = "cert-manager"
  version          = "v1.21.3"
  wait             = true
  values           = [yamlencode({ crds = { enabled = true } })]
}

resource "helm_release" "external_secrets" {
  name             = "external-secrets"
  namespace        = "external-secrets"
  create_namespace = true
  repository       = "https://charts.external-secrets.io"
  chart            = "external-secrets"
  version          = "2.15.0"
  wait             = true
  values = [yamlencode({
    installCRDs = true
    serviceAccount = {
      name        = "external-secrets"
      annotations = { "eks.amazonaws.com/role-arn" = aws_iam_role.external_secrets.arn }
    }
  })]
}

# Cluster-scoped glue that needs the CRDs above: ClusterIssuer, ClusterSecretStore, app namespaces.
resource "helm_release" "platform" {
  name       = "silteme-platform"
  namespace  = "kube-system"
  chart      = "${path.module}/../k8s/platform"
  depends_on = [helm_release.cert_manager, helm_release.external_secrets, helm_release.ingress_nginx]
  values = [yamlencode({
    acmeEmail    = var.acme_email
    region       = var.region
    environments = var.environments
  })]
}

data "aws_lb" "ingress" {
  # NLB created by the ingress-nginx Service; tagged by the AWS cloud provider.
  tags       = { "kubernetes.io/service-name" = "ingress-nginx/ingress-nginx-controller" }
  depends_on = [helm_release.ingress_nginx]
}
