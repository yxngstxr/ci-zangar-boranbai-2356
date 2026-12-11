# Network: one VPC over two AZs, three subnet tiers per AZ, one NAT instance.
#
#   public  (ALB, NAT instance)  -> route 0.0.0.0/0 via the Internet Gateway
#   app     (k3s nodes)          -> route 0.0.0.0/0 via the NAT instance
#   db      (MySQL, ClickHouse)  -> route 0.0.0.0/0 via the NAT instance, plus a NACL
#
# One NAT instance (t3.nano) instead of NAT Gateways: ~$3.8/month vs ~$33/month
# per gateway. Trade-off: single point of failure for private egress only
# (inbound traffic via the ALB is unaffected). See docs/adr/0001-single-nat-instance.md.

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${var.prefix}-vpc" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.prefix}-igw" }
}

resource "aws_subnet" "public" {
  count                   = length(var.azs)
  vpc_id                  = aws_vpc.this.id
  availability_zone       = var.azs[count.index]
  cidr_block              = var.public_subnets[count.index]
  map_public_ip_on_launch = false # only the NAT instance gets a public IP, explicitly
  tags                    = { Name = "${var.prefix}-public-${substr(var.azs[count.index], -1, 1)}", Tier = "public" }
}

resource "aws_subnet" "app" {
  count             = length(var.azs)
  vpc_id            = aws_vpc.this.id
  availability_zone = var.azs[count.index]
  cidr_block        = var.app_subnets[count.index]
  tags              = { Name = "${var.prefix}-app-${substr(var.azs[count.index], -1, 1)}", Tier = "app" }
}

resource "aws_subnet" "db" {
  count             = length(var.azs)
  vpc_id            = aws_vpc.this.id
  availability_zone = var.azs[count.index]
  cidr_block        = var.db_subnets[count.index]
  tags              = { Name = "${var.prefix}-db-${substr(var.azs[count.index], -1, 1)}", Tier = "db" }
}

# ---------- NAT instance ----------

resource "aws_security_group" "nat" {
  name        = "${var.prefix}-nat-sg"
  description = "NAT instance: forwards egress from the private tiers"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${var.prefix}-nat-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "nat_from_private" {
  for_each          = toset(concat(var.app_subnets, var.db_subnets))
  security_group_id = aws_security_group.nat.id
  description       = "Egress traffic from private subnet ${each.key}"
  cidr_ipv4         = each.key
  ip_protocol       = "-1"
}

resource "aws_vpc_security_group_egress_rule" "nat_out" {
  security_group_id = aws_security_group.nat.id
  description       = "Forward to the internet"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_instance" "nat" {
  ami = data.aws_ssm_parameter.al2023.value
  # a newer AMI release must not replace or roll running infrastructure; new environments still get the latest
  lifecycle {
    ignore_changes = [ami]
  }
  instance_type               = var.nat_instance_type
  subnet_id                   = aws_subnet.public[0].id
  vpc_security_group_ids      = [aws_security_group.nat.id]
  associate_public_ip_address = true
  source_dest_check           = false # required to forward packets that are not for itself
  iam_instance_profile        = var.instance_profile
  user_data                   = file("${path.module}/nat-userdata.sh")
  user_data_replace_on_change = true

  metadata_options {
    http_tokens = "required" # IMDSv2 only
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 8
  }

  tags = { Name = "${var.prefix}-nat", Role = "nat" }
}

# ---------- Routing ----------

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
  tags = { Name = "${var.prefix}-rt-public" }
}

resource "aws_route_table" "private" {
  for_each = toset(["app", "db"])
  vpc_id   = aws_vpc.this.id
  route {
    cidr_block           = "0.0.0.0/0"
    network_interface_id = aws_instance.nat.primary_network_interface_id
  }
  tags = { Name = "${var.prefix}-rt-${each.key}" }
}

resource "aws_route_table_association" "public" {
  count          = length(var.azs)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "app" {
  count          = length(var.azs)
  subnet_id      = aws_subnet.app[count.index].id
  route_table_id = aws_route_table.private["app"].id
}

resource "aws_route_table_association" "db" {
  count          = length(var.azs)
  subnet_id      = aws_subnet.db[count.index].id
  route_table_id = aws_route_table.private["db"].id
}

# S3 gateway endpoint: backups and attachments go to S3 without passing the NAT (free, faster).
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [for rt in aws_route_table.private : rt.id]
  tags              = { Name = "${var.prefix}-vpce-s3" }
}

# ---------- Second layer: NACL on the db subnets (stateless, deny by default) ----------

resource "aws_network_acl" "db" {
  vpc_id     = aws_vpc.this.id
  subnet_ids = aws_subnet.db[*].id
  tags       = { Name = "${var.prefix}-nacl-db" }
}

locals {
  # rule_no => [cidr, from_port, to_port, why]
  db_nacl_in = merge(
    { for i, c in var.app_subnets : 100 + i => [c, 3306, 3306, "MySQL from app tier"] },
    { for i, c in var.app_subnets : 110 + i => [c, 8123, 8123, "ClickHouse HTTP from app tier"] },
    { for i, c in var.db_subnets : 120 + i => [c, 3306, 3306, "MySQL replication between db subnets"] },
    # Return traffic for connections the DB hosts open (updates, S3, Secrets Manager, SSM).
    # NACLs are stateless, so ephemeral ports must be allowed back in. The DB ports sit
    # inside 1024-65535, so they are explicitly DENIED for everyone else first (rules 190/191).
    { 200 = ["0.0.0.0/0", 1024, 65535, "Ephemeral return traffic"] },
  )
  db_nacl_deny_in = {
    190 = [3306, "MySQL from anywhere else (public tier, internet)"]
    191 = [8123, "ClickHouse from anywhere else"]
  }
  db_nacl_out = merge(
    { for i, c in var.app_subnets : 100 + i => [c, 1024, 65535, "Replies to the app tier"] },
    { for i, c in var.db_subnets : 120 + i => [c, 3306, 3306, "Replica -> primary MySQL"] },
    { for i, c in var.db_subnets : 130 + i => [c, 1024, 65535, "Replies inside the db tier"] },
    { 200 = ["0.0.0.0/0", 443, 443, "HTTPS: packages, S3, Secrets Manager, SSM"] },
    { 210 = ["0.0.0.0/0", 80, 80, "HTTP: package mirrors"] },
  )
}

resource "aws_network_acl_rule" "db_in" {
  for_each       = local.db_nacl_in
  network_acl_id = aws_network_acl.db.id
  rule_number    = tonumber(each.key)
  egress         = false
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = each.value[0]
  from_port      = each.value[1]
  to_port        = each.value[2]
}

resource "aws_network_acl_rule" "db_deny_in" {
  for_each       = local.db_nacl_deny_in
  network_acl_id = aws_network_acl.db.id
  rule_number    = tonumber(each.key)
  egress         = false
  protocol       = "tcp"
  rule_action    = "deny"
  cidr_block     = "0.0.0.0/0"
  from_port      = each.value[0]
  to_port        = each.value[0]
}

resource "aws_network_acl_rule" "db_out" {
  for_each       = local.db_nacl_out
  network_acl_id = aws_network_acl.db.id
  rule_number    = tonumber(each.key)
  egress         = true
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = each.value[0]
  from_port      = each.value[1]
  to_port        = each.value[2]
}
