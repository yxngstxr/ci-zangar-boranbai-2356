output "subnet_plan" {
  description = "Subnet CIDRs per tier and zone."
  value = {
    public = zipmap(var.azs, local.public_subnets)
    app    = zipmap(var.azs, local.app_subnets)
    db     = zipmap(var.azs, local.db_subnets)
  }
}
