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

module "database" {
  source                  = "./modules/database"
  prefix                  = var.prefix
  region                  = var.region
  azs                     = var.azs
  db_subnet_ids           = module.network.db_subnet_ids
  db_subnet_cidrs         = local.db_subnets
  app_subnet_cidrs        = local.app_subnets
  db_sg_id                = module.security.db_sg_id
  clickhouse_sg_id        = module.security.clickhouse_sg_id
  instance_profile        = local.instance_profile
  db_secret_arn           = module.secrets.db_secret_arn
  app_secret_arn          = module.secrets.app_secret_arn
  bucket_name             = module.storage.bucket_name
  backup_retention_days   = var.backup_retention_days
  password_min_length     = var.password_min_length
  password_require_symbol = var.password_require_symbol

  # DB nodes need egress (packages) through the NAT before they boot.
  depends_on = [module.network]
}
