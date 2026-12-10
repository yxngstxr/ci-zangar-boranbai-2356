locals {
  # Subnet plan carved from var.vpc_cidr (10.18.0.0/16):
  #   public  10.18.0.0/24  (a)  10.18.1.0/24  (b)   ALB, NAT instance
  #   app     10.18.10.0/24 (a)  10.18.11.0/24 (b)   k3s server + agents  (= 10.18.10.0/23)
  #   db      10.18.20.0/24 (a)  10.18.21.0/24 (b)   MySQL primary/replica, ClickHouse (= 10.18.20.0/23)
  public_subnets = [for i, az in var.azs : cidrsubnet(var.vpc_cidr, 8, 0 + i)]
  app_subnets    = [for i, az in var.azs : cidrsubnet(var.vpc_cidr, 8, 10 + i)]
  db_subnets     = [for i, az in var.azs : cidrsubnet(var.vpc_cidr, 8, 20 + i)]

  # Learner Lab: IAM roles cannot be created; every instance uses LabInstanceProfile.
  # The least-privilege policy we would attach in a real account is in docs/iam/.
  instance_profile = "LabInstanceProfile"
}
