# Application Load Balancer in both public subnets -> k3s ingress NodePort on the agents.
# HTTPS with a self-signed certificate imported into ACM (no domain in the lab):
# browsers warn because no public CA vouches for it; with a domain we would use an
# ACM-issued certificate validated by DNS. See docs/adr/0004-tls-self-signed.md.

resource "tls_private_key" "alb" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "alb" {
  private_key_pem       = tls_private_key.alb.private_key_pem
  validity_period_hours = 24 * 90
  allowed_uses          = ["key_encipherment", "digital_signature", "server_auth"]
  dns_names             = ["*.elb.amazonaws.com", "${var.prefix}.local"]

  subject {
    common_name  = "${var.prefix}.local"
    organization = "CSS4005 ${var.prefix}"
  }
}

resource "aws_acm_certificate" "alb" {
  private_key      = tls_private_key.alb.private_key_pem
  certificate_body = tls_self_signed_cert.alb.cert_pem
  tags             = { Name = "${var.prefix}-alb-selfsigned" }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_lb" "this" {
  name                       = "${var.prefix}-alb"
  load_balancer_type         = "application"
  internal                   = false
  subnets                    = var.public_subnet_ids # 2 AZs
  security_groups            = [var.alb_sg_id]
  drop_invalid_header_fields = true
  idle_timeout               = 60
  tags                       = { Name = "${var.prefix}-alb" }
}

resource "aws_lb_target_group" "ingress" {
  name                 = "${var.prefix}-tg"
  port                 = var.ingress_nodeport
  protocol             = "HTTP"
  vpc_id               = var.vpc_id
  target_type          = "instance"
  deregistration_delay = 30

  health_check {
    path                = "/readyz" # through Traefik to the app: DB + storage reachable
    port                = "traffic-port"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = { Name = "${var.prefix}-tg" }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate.alb.arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.ingress.arn
  }
}
