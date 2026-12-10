output "alb_sg_id" {
  value = aws_security_group.alb.id
}

output "app_sg_id" {
  value = aws_security_group.app.id
}

output "db_sg_id" {
  value = aws_security_group.db.id
}

output "clickhouse_sg_id" {
  value = aws_security_group.clickhouse.id
}

output "ingress_nodeport" {
  value = local.ingress_http_nodeport
}
