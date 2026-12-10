# Personal variant -- CSS4005 Final Project. No secrets in this file.
prefix = "ci-zangar-boranbai-2356"
theme  = "Sports tournaments"
owner  = "Zangar Boranbai (s23067958)"
region = "us-east-1"
azs    = ["us-east-1a", "us-east-1b"]

vpc_cidr                = "10.18.0.0/16"
traffic_pattern         = "steady"
rpo_minutes             = 60  # 1 h
rto_minutes             = 240 # 4 h
monthly_budget_usd      = 15
db_engine               = "mysql"
clickhouse_required     = true
cluster_type            = "k3s-on-autoscaled-vms"
hpa_cpu_target          = 50
password_min_length     = 12
password_require_symbol = false
alert_cpu_pct           = 60
alert_5xx_per_min       = 10
backup_retention_days   = 7
