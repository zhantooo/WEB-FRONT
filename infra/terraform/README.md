# infra/terraform — AWS + Cloudflare, zero ClickOps

Everything the app runs on is created here: VPC, EKS, ECR, RDS PostgreSQL + RDS Proxy, ElastiCache Redis,
S3 upload buckets, Secrets Manager, IAM (GitHub OIDC, IRSA), cluster add-ons (ingress-nginx, cert-manager,
External Secrets, metrics-server), Cloudflare DNS, and an AWS budget alert.

| File | What |
| --- | --- |
| `bootstrap/` | S3 bucket for remote state (versioned, encrypted). Run once with local state. |
| `versions.tf` | Providers and the S3 backend with native lock file (`use_lockfile`, no DynamoDB) |
| `network.tf` | VPC across 3 AZs: public, private and DB subnets, one NAT (FinOps) |
| `eks.tf` | EKS cluster, managed node group (spot by default), add-ons, deploy-role access entry scoped to `silteme-dev` and `silteme-prod` |
| `data.tf` | RDS Postgres 16 (7-day backups, slow-query log, pg_stat_statements), **RDS Proxy** (connection pooling for 10K–100K), Redis (TLS), S3, app secrets per env |
| `iam.tf` | GitHub OIDC provider; deploy role (ECR push + EKS describe), read-only plan role for PRs, IRSA for app pods (S3) and External Secrets; ECR repos (immutable tags, scan on push) |
| `platform.tf` | Helm releases: ingress-nginx (NLB, TLS 1.2/1.3, HSTS, brotli, security headers, real client IP from Cloudflare, OTel), cert-manager, External Secrets, and `infra/k8s/platform` (ClusterIssuer, ClusterSecretStore, namespaces with `restricted` Pod Security) |
| `dns.tf` | Cloudflare records `@`, `api`, `dev`, `api.dev` (proxied: WAF, DDoS, CDN) and `obs` (DNS only), SPF and DMARC |
| `budget.tf` | AWS Budgets email alerts at 50/80/100% actual and 100% forecast |

## First apply

```bash
# 0. AWS credentials of an admin (only for the first apply), Cloudflare token with Zone:DNS:Edit
export CLOUDFLARE_API_TOKEN=...            # never committed
terraform -chdir=infra/terraform/bootstrap init && terraform -chdir=infra/terraform/bootstrap apply

# 1. Main stack
cd infra/terraform
terraform init -backend-config="bucket=<state_bucket output>" -backend-config="region=eu-central-1"
terraform apply -var cloudflare_zone_id=<zone id> -var tf_state_bucket=<state bucket> \
  -var 'budget_alert_emails=["team@example.com"]'

# 2. One-time: dev database on the same RDS instance (prod uses the default `silteme` DB)
#    psql "$(aws secretsmanager get-secret-value --secret-id silteme/prod/app --query SecretString --output text | jq -r .DATABASE_URL)" \
#      -c 'CREATE DATABASE silteme_dev'

# 3. Put real API keys into Secrets Manager (silteme/<env>/app: STRIPE_*, TELEGRAM_BOT_TOKEN, RESEND_API_KEY, GEMINI_API_KEY)
```

Then copy the outputs into GitHub:
- **Repository variables:** `AWS_ROLE_ARN`, `AWS_REGION`, `ECR_REGISTRY`, `EKS_CLUSTER`, `AWS_PLAN_ROLE_ARN`, `TF_STATE_BUCKET`, `CLOUDFLARE_ZONE_ID`.
- **Environment variable per environment:** `APP_ROLE_ARN` (from `app_irsa_role_arns`), set in both `dev` and `prod`.
- **Repository secret:** `CLOUDFLARE_API_TOKEN_READ` (a read-only token for PR plans).

After that `deploy-dev` deploys on every merge to `main`, and PRs that touch infra get a `terraform plan` comment.

## Cost (eu-central-1, rough, per month)

| Item | Idle baseline |
| --- | --- |
| EKS control plane | ~$73 |
| 2 × t3.large spot nodes | ~$45 |
| NAT gateway (1) + NLB | ~$50 |
| RDS db.t4g.medium + RDS Proxy | ~$75 |
| ElastiCache cache.t4g.small | ~$25 |
| ECR, S3, Secrets Manager, CloudWatch | ~$10 |
| **Total** | **≈ $280** |

During load tests the node group scales up to `node_max` (10). Spot capacity keeps that at roughly $0.03–0.04 per node-hour. Details and peak numbers go in `docs/infra/finops.md` (#35).

## Notes
- The upstream ingress-nginx project was retired in 2026 (best-effort maintenance ended). It still satisfies the course's "NGINX Ingress Controller" option. The migration path is Gateway API (for example Envoy Gateway): replace the `ingress.yaml` template and the `ingress_nginx` release.
- `terraform validate` passes locally with Terraform 1.17.3, AWS provider 6.75, Helm provider 3.3 and Cloudflare 5.30. CI runs fmt and validate on every infra PR (`.github/workflows/terraform.yml`).
