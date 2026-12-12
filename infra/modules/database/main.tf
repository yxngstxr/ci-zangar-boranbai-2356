# Self-hosted database tier (no RDS): MySQL 8.4 primary (AZ a) + async GTID
# replica (AZ b), each with a separate encrypted EBS data disk; a ClickHouse
# analytics node; hourly EBS snapshots with AWS Backup (RPO 1 h, 7-day retention)
# plus hourly mysqldump to S3 from the replica.

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

data "aws_iam_role" "lab" {
  name = "LabRole" # Learner Lab: the only role AWS Backup may use (see docs/iam/)
}

locals {
  mysql_nodes = {
    primary = { az_index = 0, ip = cidrhost(var.db_subnet_cidrs[0], 10), server_id = 1 }
    replica = { az_index = 1, ip = cidrhost(var.db_subnet_cidrs[1], 10), server_id = 2 }
  }
  clickhouse_ip = cidrhost(var.db_subnet_cidrs[0], 20)
  common_sh     = file("${path.module}/common.sh")
}

# ---------- Launch templates (one per VM role) ----------

resource "aws_launch_template" "mysql" {
  for_each = local.mysql_nodes
  name     = "${var.prefix}-lt-mysql-${each.key}"
  image_id = data.aws_ssm_parameter.al2023.value
  # a newer AMI release must not replace or roll running infrastructure; new environments still get the latest
  lifecycle {
    ignore_changes = [image_id]
  }
  instance_type = var.mysql_instance_type

  iam_instance_profile {
    name = var.instance_profile
  }

  network_interfaces {
    subnet_id          = var.db_subnet_ids[each.value.az_index]
    private_ip_address = each.value.ip
    security_groups    = [var.db_sg_id]
  }

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 10
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/mysql.sh.tftpl", {
    prefix                = var.prefix
    region                = var.region
    role                  = each.key
    db_secret_id          = var.db_secret_arn
    primary_ip            = local.mysql_nodes.primary.ip
    server_id             = each.value.server_id
    bucket                = var.bucket_name
    volume_id_nodash      = replace(aws_ebs_volume.mysql_data[each.key].id, "-", "")
    binlog_expire_seconds = var.backup_retention_days * 86400
    password_min_length   = var.password_min_length
    special_char_count    = var.password_require_symbol ? 1 : 0
    roles_sql             = file("${path.module}/../../../app/sql/mysql_roles.sql")
    common                = local.common_sh
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.prefix}-mysql-${each.key}", Role = "mysql-${each.key}" }
  }

  tags = { Name = "${var.prefix}-lt-mysql-${each.key}" }
}

resource "aws_launch_template" "clickhouse" {
  name     = "${var.prefix}-lt-clickhouse"
  image_id = data.aws_ssm_parameter.al2023.value
  # a newer AMI release must not replace or roll running infrastructure; new environments still get the latest
  lifecycle {
    ignore_changes = [image_id]
  }
  instance_type = var.clickhouse_instance_type

  iam_instance_profile {
    name = var.instance_profile
  }

  network_interfaces {
    subnet_id          = var.db_subnet_ids[0]
    private_ip_address = local.clickhouse_ip
    security_groups    = [var.clickhouse_sg_id]
  }

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 20
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/clickhouse.sh.tftpl", {
    prefix        = var.prefix
    region        = var.region
    app_secret_id = var.app_secret_arn
    app_subnets   = var.app_subnet_cidrs
    common        = local.common_sh
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.prefix}-clickhouse", Role = "clickhouse" }
  }

  tags = { Name = "${var.prefix}-lt-clickhouse" }
}

# ---------- MySQL data disks (separate from the OS disk) ----------

resource "aws_ebs_volume" "mysql_data" {
  for_each          = local.mysql_nodes
  availability_zone = var.azs[each.value.az_index]
  size              = var.mysql_data_gb
  type              = "gp3"
  encrypted         = true
  tags = {
    Name   = "${var.prefix}-mysql-${each.key}-data"
    Backup = "hourly" # selected by the AWS Backup plan below
  }
}

# ---------- Instances ----------

# Log group for the MySQL / ClickHouse logs shipped by the CloudWatch agent on the VMs. Created here
# (and awaited by the instances) so the agent never creates it first and breaks terraform apply.
resource "aws_cloudwatch_log_group" "db" {
  name              = "/${var.prefix}/db"
  retention_in_days = var.backup_retention_days
}

resource "aws_instance" "mysql" {
  for_each   = local.mysql_nodes
  depends_on = [aws_cloudwatch_log_group.db]
  tags       = { Name = "${var.prefix}-mysql-${each.key}", Role = "mysql-${each.key}" }

  launch_template {
    id      = aws_launch_template.mysql[each.key].id
    version = aws_launch_template.mysql[each.key].latest_version
  }

  lifecycle {
    ignore_changes = [launch_template] # roll DB nodes deliberately, never by accident
  }
}

resource "aws_volume_attachment" "mysql_data" {
  for_each    = local.mysql_nodes
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.mysql_data[each.key].id
  instance_id = aws_instance.mysql[each.key].id
}

resource "aws_instance" "clickhouse" {
  depends_on = [aws_cloudwatch_log_group.db]
  tags       = { Name = "${var.prefix}-clickhouse", Role = "clickhouse" }

  launch_template {
    id      = aws_launch_template.clickhouse.id
    version = aws_launch_template.clickhouse.latest_version
  }

  lifecycle {
    ignore_changes = [launch_template]
  }
}

# ---------- Scheduled snapshots: AWS Backup (DLM cannot use LabRole) ----------

resource "aws_backup_vault" "this" {
  name          = "${var.prefix}-vault"
  force_destroy = true
}

resource "aws_backup_plan" "this" {
  name = "${var.prefix}-db-hourly"

  rule {
    rule_name         = "hourly-ebs-snapshots"
    target_vault_name = aws_backup_vault.this.name
    schedule          = "cron(0 * ? * * *)" # every hour = RPO 1 h
    start_window      = 60
    completion_window = 120
    lifecycle {
      delete_after = var.backup_retention_days
    }
  }
}

resource "aws_backup_selection" "mysql_data" {
  name         = "${var.prefix}-mysql-data"
  plan_id      = aws_backup_plan.this.id
  iam_role_arn = data.aws_iam_role.lab.arn
  resources    = [for v in aws_ebs_volume.mysql_data : v.arn]
}
