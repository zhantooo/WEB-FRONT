# infra

* `terraform/`: AWS (VPC, EKS, ECR, RDS + RDS Proxy, ElastiCache, S3, IAM/OIDC, Secrets Manager, budget), cluster add-ons and Cloudflare DNS. See [terraform/README.md](terraform/README.md).
* `k8s/silteme/`: Helm chart for web, api and worker (`values-dev.yaml`, `values-prod.yaml`). See [k8s/README.md](k8s/README.md).
* `k8s/platform/`: cluster-scoped objects (ClusterIssuer, ClusterSecretStore, namespaces) installed by Terraform.
* `otel/`: OpenTelemetry Collector, dashboards and alerts (#30, #31).
