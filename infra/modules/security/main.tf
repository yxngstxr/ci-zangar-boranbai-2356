# Security groups chained by reference (not by CIDR):
#   internet --80/443--> alb --NodePort--> app (k3s nodes) --3306/8123--> db / clickhouse
# No 0.0.0.0/0 inbound anywhere except the ALB on 80/443.

locals {
  ingress_http_nodeport  = 30080 # Traefik "web" entrypoint exposed as NodePort
  ingress_https_nodeport = 30443 # Traefik "websecure" (not used by the ALB, kept closed)
}

resource "aws_security_group" "alb" {
  name        = "${var.prefix}-alb-sg"
  description = "ALB: HTTP/HTTPS from the internet"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.prefix}-alb-sg" }
}

resource "aws_security_group" "app" {
  name        = "${var.prefix}-app-sg"
  description = "k3s nodes: NodePort from the ALB, cluster traffic between nodes"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.prefix}-app-sg" }
}

resource "aws_security_group" "db" {
  name        = "${var.prefix}-db-sg"
  description = "MySQL primary/replica: 3306 from the app tier and between DB nodes"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.prefix}-db-sg" }
}

resource "aws_security_group" "clickhouse" {
  name        = "${var.prefix}-clickhouse-sg"
  description = "ClickHouse: HTTP 8123 from the app tier"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.prefix}-clickhouse-sg" }
}

# ---------- ALB ----------
resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from the internet (redirected to HTTPS)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from the internet"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  security_group_id            = aws_security_group.alb.id
  description                  = "To the ingress NodePort on the k3s nodes"
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = local.ingress_http_nodeport
  to_port                      = local.ingress_http_nodeport
}

# ---------- App (k3s nodes) ----------
resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  security_group_id            = aws_security_group.app.id
  description                  = "Ingress NodePort from the ALB only"
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = local.ingress_http_nodeport
  to_port                      = local.ingress_http_nodeport
}

resource "aws_vpc_security_group_ingress_rule" "app_self" {
  security_group_id            = aws_security_group.app.id
  description                  = "k3s cluster traffic between nodes (API 6443, kubelet 10250, flannel VXLAN 8472/udp)"
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "-1"
}

resource "aws_vpc_security_group_egress_rule" "app_out" {
  security_group_id = aws_security_group.app.id
  description       = "Egress via NAT: ECR, Secrets Manager, SSM, packages; and to the DB tier"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# ---------- MySQL ----------
resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = aws_security_group.db.id
  description                  = "MySQL from the k3s nodes only"
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 3306
  to_port                      = 3306
}

resource "aws_vpc_security_group_ingress_rule" "db_self" {
  security_group_id            = aws_security_group.db.id
  description                  = "Replication: replica connects to primary"
  referenced_security_group_id = aws_security_group.db.id
  ip_protocol                  = "tcp"
  from_port                    = 3306
  to_port                      = 3306
}

resource "aws_vpc_security_group_egress_rule" "db_out" {
  security_group_id = aws_security_group.db.id
  description       = "Egress via NAT: packages, S3 backups, Secrets Manager, SSM"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# ---------- ClickHouse ----------
resource "aws_vpc_security_group_ingress_rule" "ch_from_app" {
  security_group_id            = aws_security_group.clickhouse.id
  description                  = "ClickHouse HTTP from the k3s nodes only"
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 8123
  to_port                      = 8123
}

resource "aws_vpc_security_group_egress_rule" "ch_out" {
  security_group_id = aws_security_group.clickhouse.id
  description       = "Egress via NAT: packages, Secrets Manager, SSM"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# Encryption at rest for every new EBS volume in the region (account-level default).
resource "aws_ebs_encryption_by_default" "this" {
  enabled = true
}
