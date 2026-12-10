# Root module: wires the modules together. Added milestone by milestone:
#   M2 network, security, storage, secrets   M3 database   M4 registry, cluster, loadbalancer
#   M6 monitoring

module "network" {
  source           = "./modules/network"
  prefix           = var.prefix
  region           = var.region
  azs              = var.azs
  vpc_cidr         = var.vpc_cidr
  public_subnets   = local.public_subnets
  app_subnets      = local.app_subnets
  db_subnets       = local.db_subnets
  instance_profile = local.instance_profile
}

module "security" {
  source = "./modules/security"
  prefix = var.prefix
  vpc_id = module.network.vpc_id
}

module "storage" {
  source                = "./modules/storage"
  prefix                = var.prefix
  region                = var.region
  backup_retention_days = var.backup_retention_days
}

module "secrets" {
  source = "./modules/secrets"
  prefix = var.prefix
}
