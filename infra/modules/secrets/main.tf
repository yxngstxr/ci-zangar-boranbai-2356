# All credentials are generated here and stored in AWS Secrets Manager.
# Nothing is written to git, user data or outputs. The values do live in the
# Terraform state, which is why state is in an encrypted, private, TLS-only,
# versioned S3 bucket (infra/bootstrap).
#
# Password policy (variant): length >= 12, symbol NOT required. Generated
# passwords: 24 chars, upper + lower + digits, no symbols (also avoids quoting
# problems in connection URLs and shell scripts). CI checks them against the policy.

locals {
  db_users = ["admin", "app_rw", "app_ro", "repl", "backup"]
}

resource "random_password" "db" {
  for_each    = toset(local.db_users)
  length      = 24
  special     = false
  min_upper   = 2
  min_lower   = 2
  min_numeric = 2
}

resource "random_password" "clickhouse" {
  length      = 24
  special     = false
  min_upper   = 2
  min_lower   = 2
  min_numeric = 2
}

resource "random_password" "secret_key" {
  length  = 48
  special = false
}

resource "random_password" "k3s_token" {
  length  = 64
  special = false
}

# 1) Database credentials: read by the DB servers at boot.
resource "aws_secretsmanager_secret" "db" {
  name                    = "${var.prefix}/db"
  description             = "MySQL passwords: admin, app_rw, app_ro, repl, backup"
  recovery_window_in_days = 0 # allow destroy -> apply in the lab without name clashes
}

resource "aws_secretsmanager_secret_version" "db" {
  secret_id     = aws_secretsmanager_secret.db.id
  secret_string = jsonencode({ for u in local.db_users : u => random_password.db[u].result })
}

# 2) App credentials: read at deploy time to build the Kubernetes Secret.
resource "aws_secretsmanager_secret" "app" {
  name                    = "${var.prefix}/app"
  description             = "App: SECRET_KEY, DB_PASSWORD (app_rw), CLICKHOUSE_PASSWORD"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "app" {
  secret_id = aws_secretsmanager_secret.app.id
  secret_string = jsonencode({
    SECRET_KEY          = random_password.secret_key.result
    DB_PASSWORD         = random_password.db["app_rw"].result
    CLICKHOUSE_PASSWORD = random_password.clickhouse.result
  })
}

# 3) k3s join token: read by the server and every agent at boot.
resource "aws_secretsmanager_secret" "k3s" {
  name                    = "${var.prefix}/k3s-token"
  description             = "k3s cluster join token"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "k3s" {
  secret_id     = aws_secretsmanager_secret.k3s.id
  secret_string = random_password.k3s_token.result
}
