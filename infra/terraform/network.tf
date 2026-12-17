data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, 3)
}

module "vpc" {
  source = "git::https://github.com/terraform-aws-modules/terraform-aws-vpc.git?ref=v6.9.0"

  name = var.name
  cidr = "10.40.0.0/16"
  azs  = local.azs

  private_subnets  = ["10.40.0.0/19", "10.40.32.0/19", "10.40.64.0/19"]
  public_subnets   = ["10.40.96.0/22", "10.40.100.0/22", "10.40.104.0/22"]
  database_subnets = ["10.40.112.0/24", "10.40.113.0/24", "10.40.114.0/24"]

  enable_nat_gateway           = true
  single_nat_gateway           = true # FinOps: one NAT (~$32/mo) instead of three; acceptable for this stage
  create_database_subnet_group = true

  public_subnet_tags  = { "kubernetes.io/role/elb" = 1 }
  private_subnet_tags = { "kubernetes.io/role/internal-elb" = 1 }
}
