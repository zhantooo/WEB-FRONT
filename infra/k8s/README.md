# infra/k8s — Helm chart `silteme`

One chart deploys web, api and worker per environment (`silteme-dev` and `silteme-prod` namespaces).

| Concern | Where |
| --- | --- |
| Probes | api: `/healthz` (liveness/startup), `/readyz` (readiness, checks DB); web: `/api/healthz`; worker: heartbeat file (exec) |
| Requests/limits, HPA (CPU+memory), PDB | `values.yaml` → overridden in `values-dev.yaml` / `values-prod.yaml` |
| Zero-downtime | `maxUnavailable: 0`, `preStop` sleep, graceful SIGTERM in api/worker |
| Migrations | `migrate-job.yaml`: Helm pre-install/pre-upgrade Job (forward-only); failure aborts the release |
| Secrets | `ExternalSecret` from AWS Secrets Manager (`silteme/<env>/app`); nothing secret in git |
| Ingress | NGINX: TLS via cert-manager, HTTP→HTTPS, per-IP rate limits, body-size cap; headers/HSTS/brotli set in the controller config (Terraform) |
| Hardening | non-root uid 1000, read-only rootfs, all capabilities dropped, seccomp RuntimeDefault, default-deny NetworkPolicy |

```bash
helm lint infra/k8s/silteme -f infra/k8s/silteme/values-dev.yaml
helm upgrade --install silteme infra/k8s/silteme -n silteme-dev -f infra/k8s/silteme/values-dev.yaml \
  --set image.registry=$ECR_REGISTRY --set image.tag=$SHA --atomic --wait
```
CI does the same in `.github/workflows/_deploy.yml`.

During load tests set `ingress.rateLimit.whitelist` to the load-generator CIDRs, otherwise the per-IP limit returns 429s.
