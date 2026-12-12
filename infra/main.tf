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

module "registry" {
  source = "./modules/registry"
  prefix = var.prefix
}

module "loadbalancer" {
  source            = "./modules/loadbalancer"
  prefix            = var.prefix
  vpc_id            = module.network.vpc_id
  public_subnet_ids = module.network.public_subnet_ids
  alb_sg_id         = module.security.alb_sg_id
  ingress_nodeport  = module.security.ingress_nodeport
}

module "cluster" {
  source           = "./modules/cluster"
  prefix           = var.prefix
  region           = var.region
  app_subnet_ids   = module.network.app_subnet_ids
  app_subnet_cidrs = local.app_subnets
  app_sg_id        = module.security.app_sg_id
  instance_profile = local.instance_profile
  k3s_secret_arn   = module.secrets.k3s_secret_arn
  target_group_arn = module.loadbalancer.target_group_arn
  ingress_nodeport = module.security.ingress_nodeport
  hpa_cpu_target   = var.hpa_cpu_target

  depends_on = [module.network]
}

module "monitoring" {
  source                  = "./modules/monitoring"
  prefix                  = var.prefix
  region                  = var.region
  alert_email             = var.alert_email
  alert_cpu_pct           = var.alert_cpu_pct
  alert_5xx_per_min       = var.alert_5xx_per_min
  log_retention_days      = var.backup_retention_days
  db_log_group            = module.database.db_log_group
  asg_name                = "${var.prefix}-asg-k3s-agents" # same name as module.cluster (a literal keeps this module independent of cluster changes)
  alb_arn_suffix          = module.loadbalancer.alb_arn_suffix
  target_group_arn_suffix = module.loadbalancer.target_group_arn_suffix
  instance_ids = {
    mysql_primary = module.database.instance_ids.mysql_primary
    mysql_replica = module.database.instance_ids.mysql_replica
    clickhouse    = module.database.instance_ids.clickhouse
    nat           = module.network.nat_instance_id
  }
}
