# Only names/ARNs are exported, never values.
output "db_secret_arn" {
  value = aws_secretsmanager_secret.db.arn
}

output "app_secret_arn" {
  value = aws_secretsmanager_secret.app.arn
}

output "k3s_secret_arn" {
  value = aws_secretsmanager_secret.k3s.arn
}

output "secret_names" {
  value = [aws_secretsmanager_secret.db.name, aws_secretsmanager_secret.app.name, aws_secretsmanager_secret.k3s.name]
}
