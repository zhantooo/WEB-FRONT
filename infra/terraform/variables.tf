variable "region" {
  description = "AWS region. eu-central-1 (Frankfurt) is the lowest-latency EU region from Almaty with EKS."
  type        = string
  default     = "eu-central-1"
}

variable "name" {
  type    = string
  default = "silteme"
}

variable "domain" {
  description = "Apex .kz domain registered at a KZ registrar, delegated to Cloudflare nameservers."
  type        = string
  default     = "silteme.kz"
}

variable "cloudflare_zone_id" {
  description = "Cloudflare zone id of var.domain (empty = skip DNS records)."
  type        = string
  default     = ""
}

variable "github_repo" {
  description = "owner/repo allowed to assume the deploy role through GitHub OIDC."
  type        = string
  default     = "Kulynym/WEB-FRONT"
}

variable "kubernetes_version" {
  type    = string
  default = "1.33"
}

variable "node_instance_types" {
  description = "Spot-friendly mix for the app node group (several types raise spot availability)."
  type        = list(string)
  default     = ["t3.large", "t3a.large", "m5.large"]
}

variable "node_capacity_type" {
  description = "SPOT for dev/load-test savings, ON_DEMAND for a steady prod."
  type        = string
  default     = "SPOT"
}

variable "node_min" {
  type    = number
  default = 2
}

variable "node_max" {
  description = "Upper bound for the 100K-user load tier."
  type        = number
  default     = 10
}

variable "db_instance_class" {
  type    = string
  default = "db.t4g.medium"
}

variable "redis_node_type" {
  type    = string
  default = "cache.t4g.small"
}

variable "acme_email" {
  description = "Let's Encrypt registration email (team alias)."
  type        = string
  default     = "ops@silteme.kz"
}

variable "monthly_budget_usd" {
  description = "AWS Budgets alert threshold (FinOps guard against surprise bills)."
  type        = number
  default     = 300
}

variable "budget_alert_emails" {
  type    = list(string)
  default = []
}

variable "environments" {
  description = "App environments sharing the cluster, one namespace each."
  type        = list(string)
  default     = ["dev", "prod"]
}
