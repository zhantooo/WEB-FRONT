# Copy these into GitHub repo variables (Settings → Secrets and variables → Actions → Variables).
output "AWS_ROLE_ARN" {
  value = aws_iam_role.github_deploy.arn
}
output "AWS_REGION" {
  value = var.region
}
output "ECR_REGISTRY" {
  value = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.region}.amazonaws.com"
}
output "EKS_CLUSTER" {
  value = module.eks.cluster_name
}

# Helm values (serviceAccount.roleArn per environment).
output "app_irsa_role_arns" {
  value = { for e, r in aws_iam_role.app : e => r.arn }
}
output "ingress_lb_hostname" {
  value = data.aws_lb.ingress.dns_name
}
output "rds_proxy_endpoint" {
  value = aws_db_proxy.pg.endpoint
}
output "AWS_PLAN_ROLE_ARN" {
  value = aws_iam_role.github_plan.arn
}
