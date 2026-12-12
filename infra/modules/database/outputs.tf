output "mysql_primary_ip" {
  value = aws_instance.mysql["primary"].private_ip
}

output "mysql_replica_ip" {
  value = aws_instance.mysql["replica"].private_ip
}

output "clickhouse_ip" {
  value = aws_instance.clickhouse.private_ip
}

output "instance_ids" {
  value = {
    mysql_primary = aws_instance.mysql["primary"].id
    mysql_replica = aws_instance.mysql["replica"].id
    clickhouse    = aws_instance.clickhouse.id
  }
}

output "db_log_group" {
  value = aws_cloudwatch_log_group.db.name
}
