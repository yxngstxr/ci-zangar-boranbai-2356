# k3s cluster (variant: k3s-on-autoscaled-vms): one server VM in app-a and an Auto
# Scaling Group of agents (min 2) across app-a and app-b, built from a launch
# template that joins the cluster at boot. The app tier runs here; the DB does not.

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

locals {
  server_ip   = cidrhost(var.app_subnet_cidrs[0], 10)
  node_common = file("${path.module}/node-common.sh")
}

# ---------- server ----------

resource "aws_launch_template" "server" {
  name     = "${var.prefix}-lt-k3s-server"
  image_id = data.aws_ssm_parameter.al2023.value
  # a newer AMI release must not replace or roll running infrastructure; new environments still get the latest
  lifecycle {
    ignore_changes = [image_id]
  }
  instance_type = var.server_instance_type

  iam_instance_profile {
    name = var.instance_profile
  }

  network_interfaces {
    subnet_id          = var.app_subnet_ids[0]
    private_ip_address = local.server_ip
    security_groups    = [var.app_sg_id]
  }

  metadata_options {
    http_tokens                 = "required"
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 2 # pods use the node role through IMDS (S3)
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

  user_data = base64encode(templatefile("${path.module}/server.sh.tftpl", {
    prefix           = var.prefix
    region           = var.region
    k3s_secret_id    = var.k3s_secret_arn
    k3s_version      = var.k3s_version
    ingress_nodeport = var.ingress_nodeport
    node_common      = local.node_common
  }))

  tags = { Name = "${var.prefix}-lt-k3s-server" }
}

resource "aws_instance" "server" {
  launch_template {
    id      = aws_launch_template.server.id
    version = aws_launch_template.server.latest_version
  }
  tags = { Name = "${var.prefix}-k3s-server", Role = "k3s-server" }

  lifecycle {
    ignore_changes = [launch_template]
  }
}

# ---------- agents (ASG) ----------

resource "aws_launch_template" "agent" {
  name     = "${var.prefix}-lt-k3s-agent"
  image_id = data.aws_ssm_parameter.al2023.value
  # a newer AMI release must not replace or roll running infrastructure; new environments still get the latest
  lifecycle {
    ignore_changes = [image_id]
  }
  instance_type = var.agent_instance_type

  iam_instance_profile {
    name = var.instance_profile
  }

  vpc_security_group_ids = [var.app_sg_id]

  metadata_options {
    http_tokens                 = "required"
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 2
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

  user_data = base64encode(templatefile("${path.module}/agent.sh.tftpl", {
    prefix        = var.prefix
    region        = var.region
    k3s_secret_id = var.k3s_secret_arn
    k3s_version   = var.k3s_version
    server_ip     = local.server_ip
    node_common   = local.node_common
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.prefix}-k3s-agent", Role = "k3s-agent" }
  }

  tags = { Name = "${var.prefix}-lt-k3s-agent" }
}

resource "aws_autoscaling_group" "agents" {
  name                      = "${var.prefix}-asg-k3s-agents"
  min_size                  = var.agent_min
  max_size                  = var.agent_max
  desired_capacity          = var.agent_min
  vpc_zone_identifier       = var.app_subnet_ids # both AZs
  health_check_type         = "EC2"              # not ELB: /readyz also checks the DB, a DB outage must not recycle all nodes
  health_check_grace_period = 420
  target_group_arns         = [var.target_group_arn]
  default_instance_warmup   = 300
  metrics_granularity       = "1Minute"
  enabled_metrics           = ["GroupDesiredCapacity", "GroupInServiceInstances", "GroupMinSize", "GroupMaxSize", "GroupTotalInstances"] # node-scaling chart

  launch_template {
    id      = aws_launch_template.agent.id
    version = aws_launch_template.agent.latest_version
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 50
    }
  }

  dynamic "tag" {
    for_each = { Project = var.prefix, Name = "${var.prefix}-k3s-agent" }
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  depends_on = [aws_instance.server]
}

# Node-level scaling for a STEADY traffic pattern: a modest target-tracking policy on
# average CPU (pods scale first with the HPA at ${var.hpa_cpu_target}%; nodes follow).
resource "aws_autoscaling_policy" "cpu_target" {
  name                      = "${var.prefix}-asg-cpu-target"
  autoscaling_group_name    = aws_autoscaling_group.agents.name
  policy_type               = "TargetTrackingScaling"
  estimated_instance_warmup = 300

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = var.node_cpu_target
  }
}
