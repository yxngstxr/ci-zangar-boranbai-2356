output "subnet_plan" {
  description = "Subnet CIDRs per tier and zone."
  value = {
    public = zipmap(var.azs, local.public_subnets)
    app    = zipmap(var.azs, local.app_subnets)
    db     = zipmap(var.azs, local.db_subnets)
  }
}

output "vpc_id" {
  value = module.network.vpc_id
}

output "nat_instance_id" {
  value = module.network.nat_instance_id
}

output "bucket_name" {
  value = module.storage.bucket_name
}

output "secret_names" {
  value = module.secrets.secret_names
}

output "database" {
  value = {
    mysql_primary_ip = module.database.mysql_primary_ip
    mysql_replica_ip = module.database.mysql_replica_ip
    clickhouse_ip    = module.database.clickhouse_ip
    instance_ids     = module.database.instance_ids
  }
}

output "ecr_repository_url" {
  value = module.registry.repository_url
}

output "alb_url" {
  value = "https://${module.loadbalancer.alb_dns_name}"
}

output "cluster" {
  value = {
    server_id = module.cluster.server_id
    server_ip = module.cluster.server_ip
    asg_name  = module.cluster.asg_name
  }
}

output "monitoring" {
  value = {
    sns_topic_arn = module.monitoring.sns_topic_arn
    app_log_group = module.monitoring.app_log_group
    dashboards    = module.monitoring.dashboards
    alarms        = module.monitoring.alarm_names
  }
}
