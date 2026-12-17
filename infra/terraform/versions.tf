terraform {
  required_version = ">= 1.10"

  required_providers {
    aws        = { source = "hashicorp/aws", version = "~> 6.0" }
    helm       = { source = "hashicorp/helm", version = "~> 3.0" }
    random     = { source = "hashicorp/random", version = "~> 3.6" }
    cloudflare = { source = "cloudflare/cloudflare", version = "~> 5.0" }
  }

  # Remote state with native S3 locking (no DynamoDB table). Bucket comes from ./bootstrap.
  # terraform init -backend-config="bucket=<state bucket>" -backend-config="region=<region>"
  backend "s3" {
    key          = "silteme/platform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { project = "silteme", managed-by = "terraform", repo = "Kulynym/WEB-FRONT" }
  }
}

# Helm talks to the cluster created in this same root module (exec auth, no static kubeconfig).
provider "helm" {
  kubernetes = {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region]
    }
  }
}

# Token from the environment: CLOUDFLARE_API_TOKEN (Zone:DNS:Edit on the .kz zone only).
provider "cloudflare" {}
