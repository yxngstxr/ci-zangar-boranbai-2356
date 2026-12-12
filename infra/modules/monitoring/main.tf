# M6 monitoring: SNS topic + email, six CloudWatch alarms, two dashboards, the application log group.
#
# Metric sources:
#   AWS/ApplicationELB, AWS/EC2, AWS/AutoScaling  - provided by AWS
#   CI/App, CI/K3s                                - published every minute by the metrics-publisher pod
#                                                   (k8s/50-observability.yaml): RED from the app's /metrics,
#                                                   node / pod / HPA state from the Kubernetes API
#   CI/MySQL                                      - replication lag, published by a timer on the DB VMs

locals {
  ns_app = "CI/App"
  ns_k3s = "CI/K3s"
  ns_db  = "CI/MySQL"
}

# ---------------------------------------------------------------- notifications
resource "aws_sns_topic" "alerts" {
  name = "${var.prefix}-alerts"
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alert_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email # the recipient must confirm the subscription once (link in the first email)
}

# ---------------------------------------------------------------- logs
resource "aws_cloudwatch_log_group" "app" {
  name              = "/${var.prefix}/app"
  retention_in_days = var.log_retention_days
}

# MySQL error + slow-query logs and ClickHouse logs, shipped by the CloudWatch agent on the DB VMs
resource "aws_cloudwatch_log_group" "db" {
  name              = "/${var.prefix}/db"
  retention_in_days = var.log_retention_days
}

# Saved Logs Insights queries (CloudWatch -> Logs Insights -> Queries -> Saved)
resource "aws_cloudwatch_query_definition" "trace_request" {
  name            = "${var.prefix}/follow-one-request-id"
  log_group_names = [aws_cloudwatch_log_group.app.name]
  query_string    = <<-EOQ
    # replace the id with the X-Request-Id response header of the request to follow
    fields @timestamp, @logStream, method, path, status, duration_ms, msg
    | filter request_id = "PASTE-REQUEST-ID-HERE"
    | sort @timestamp asc
  EOQ
}

resource "aws_cloudwatch_query_definition" "app_errors" {
  name            = "${var.prefix}/app-errors-5xx"
  log_group_names = [aws_cloudwatch_log_group.app.name]
  query_string    = <<-EOQ
    fields @timestamp, request_id, method, path, status, duration_ms
    | filter status >= 500
    | sort @timestamp desc
    | limit 50
  EOQ
}

resource "aws_cloudwatch_query_definition" "slowest_routes" {
  name            = "${var.prefix}/slowest-routes"
  log_group_names = [aws_cloudwatch_log_group.app.name]
  query_string    = <<-EOQ
    filter path != "/readyz" and path != "/healthz" and path != "/metrics"
    | stats count(*) as requests, avg(duration_ms) as avg_ms, pct(duration_ms, 95) as p95_ms by method, path
    | sort p95_ms desc
  EOQ
}

resource "aws_cloudwatch_query_definition" "db_errors" {
  name            = "${var.prefix}/database-errors"
  log_group_names = [aws_cloudwatch_log_group.db.name]
  query_string    = <<-EOQ
    fields @timestamp, @logStream, @message
    | filter @message like /(?i)error|warn|fail|denied/
    | sort @timestamp desc
    | limit 50
  EOQ
}

# ---------------------------------------------------------------- alarms
# Variant thresholds: CPU 60 %, 5xx 10 per minute.
resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  alarm_name          = "${var.prefix}-cpu-high"
  alarm_description   = "Average CPU of the k3s agent nodes above ${var.alert_cpu_pct} % (variant threshold)."
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  dimensions          = { AutoScalingGroupName = var.asg_name }
  statistic           = "Average"
  period              = 300 # basic monitoring publishes every 5 minutes
  evaluation_periods  = 1
  threshold           = var.alert_cpu_pct
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "alb_5xx" {
  alarm_name          = "${var.prefix}-alb-5xx"
  alarm_description   = "More than ${var.alert_5xx_per_min} HTTP 5xx per minute returned by the app (variant threshold)."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  dimensions          = { LoadBalancer = var.alb_arn_suffix }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = var.alert_5xx_per_min
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching" # no traffic = no errors
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "unhealthy_targets" {
  alarm_name          = "${var.prefix}-unhealthy-targets"
  alarm_description   = "At least one ALB target fails its /readyz health check for 2 minutes."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  dimensions          = { LoadBalancer = var.alb_arn_suffix, TargetGroup = var.target_group_arn_suffix }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "p95_latency" {
  alarm_name          = "${var.prefix}-p95-latency"
  alarm_description   = "p95 response time of the app above 1 s for 3 minutes."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "TargetResponseTime"
  dimensions          = { LoadBalancer = var.alb_arn_suffix }
  extended_statistic  = "p95"
  period              = 60
  evaluation_periods  = 3
  threshold           = 1
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "replication_lag" {
  alarm_name          = "${var.prefix}-mysql-replication-lag"
  alarm_description   = "MySQL replica is more than 120 s behind the primary, or replication is stopped (the RPO is 1 h). Missing data counts as breaching: nobody is reporting as a replica."
  namespace           = local.ns_db
  metric_name         = "ReplicationLagSeconds"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 120
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "db_down" {
  alarm_name          = "${var.prefix}-db-unreachable-from-app"
  alarm_description   = "The app cannot reach its database (db_up gauge from /metrics is 0)."
  namespace           = local.ns_app
  metric_name         = "DbUp"
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "notBreaching" # a stopped publisher is visible on the dashboard, not paged as a DB outage
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# ---------------------------------------------------------------- dashboards
locals {
  w = 8 # three widgets per row
  h = 6
}

resource "aws_cloudwatch_dashboard" "app" {
  dashboard_name = "${var.prefix}-app"
  dashboard_body = jsonencode({
    widgets = [
      { type = "text", x = 0, y = 0, width = 24, height = 1,
      properties = { markdown = "## Application: RED (rate, errors, duration) and scaling - ${var.prefix}" } },
      { type = "metric", x = 0, y = 1, width = local.w, height = local.h, properties = {
        title = "Rate: requests per minute (ALB and app /metrics)", region = var.region, period = 60, stat = "Sum", view = "timeSeries",
        metrics = [
          ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", var.alb_arn_suffix, { label = "ALB RequestCount" }],
          [local.ns_app, "Requests", { label = "app http_requests_total" }]
      ] } },
      { type = "metric", x = 8, y = 1, width = local.w, height = local.h, properties = {
        title       = "Errors: 5xx per minute (alarm at ${var.alert_5xx_per_min})", region = var.region, period = 60, stat = "Sum", view = "timeSeries",
        annotations = { horizontal = [{ label = "alarm", value = var.alert_5xx_per_min, color = "#d62728" }] },
        metrics = [
          ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", var.alb_arn_suffix, { label = "target 5xx" }],
          ["AWS/ApplicationELB", "HTTPCode_ELB_5XX_Count", "LoadBalancer", var.alb_arn_suffix, { label = "ALB 5xx" }],
          [local.ns_app, "Errors5xx", { label = "app 5xx" }]
      ] } },
      { type = "metric", x = 16, y = 1, width = local.w, height = local.h, properties = {
        title       = "Duration: response time (s)", region = var.region, period = 60, view = "timeSeries",
        annotations = { horizontal = [{ label = "p95 alarm", value = 1, color = "#d62728" }] },
        metrics = [
          ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_arn_suffix, { stat = "p50", label = "ALB p50" }],
          ["...", { stat = "p95", label = "ALB p95" }],
          ["...", { stat = "p99", label = "ALB p99" }],
          [local.ns_app, "LatencyAvgSeconds", { stat = "Average", label = "app avg (from /metrics)" }]
      ] } },
      { type = "metric", x = 0, y = 7, width = local.w, height = local.h, properties = {
        title = "ALB targets: healthy / unhealthy", region = var.region, period = 60, stat = "Maximum", view = "timeSeries",
        metrics = [
          ["AWS/ApplicationELB", "HealthyHostCount", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", var.target_group_arn_suffix],
          [".", "UnHealthyHostCount", ".", ".", ".", ".", { color = "#d62728" }]
      ] } },
      { type = "metric", x = 8, y = 7, width = local.w, height = local.h, properties = {
        title = "Pods: running / ready, HPA replicas", region = var.region, period = 60, stat = "Maximum", view = "timeSeries",
        metrics = [
          [local.ns_k3s, "PodsRunning", { label = "pods running" }],
          [".", "PodsReady", { label = "pods ready" }],
          [".", "HpaCurrentReplicas", { label = "HPA current" }],
          [".", "HpaDesiredReplicas", { label = "HPA desired" }],
          [".", "HpaMaxReplicas", { label = "HPA max", color = "#7f7f7f" }]
      ] } },
      { type = "metric", x = 16, y = 7, width = local.w, height = local.h, properties = {
        title       = "HPA: pod CPU vs target (50 %)", region = var.region, period = 60, stat = "Maximum", view = "timeSeries",
        annotations = { horizontal = [{ label = "HPA target", value = 50, color = "#ff7f0e" }] },
      metrics = [[local.ns_k3s, "HpaCpuUtilizationPercent", { label = "average pod CPU / request" }]] } },
      { type = "metric", x = 0, y = 13, width = local.w, height = local.h, properties = {
        title = "App: items stored, database reachable", region = var.region, period = 60, stat = "Maximum", view = "timeSeries",
        metrics = [
          [local.ns_app, "ItemsTotal", { label = "items_total" }],
          [".", "DbUp", { label = "db_up (1 = ok)", yAxis = "right" }]
      ] } },
      { type = "log", x = 8, y = 13, width = 16, height = local.h, properties = {
        title = "Latest app errors (Logs Insights)", region = var.region, view = "table",
      query = "SOURCE '${aws_cloudwatch_log_group.app.name}' | fields @timestamp, request_id, method, path, status, duration_ms | filter status >= 500 | sort @timestamp desc | limit 20" } }
    ]
  })
}

resource "aws_cloudwatch_dashboard" "infra" {
  dashboard_name = "${var.prefix}-infra"
  dashboard_body = jsonencode({
    widgets = [
      { type = "text", x = 0, y = 0, width = 24, height = 1,
      properties = { markdown = "## Infrastructure: nodes, databases, alarms - ${var.prefix}" } },
      { type = "metric", x = 0, y = 1, width = local.w, height = local.h, properties = {
        title       = "k3s agent nodes: average CPU (alarm at ${var.alert_cpu_pct} %)", region = var.region, period = 300, stat = "Average", view = "timeSeries",
        annotations = { horizontal = [{ label = "alarm", value = var.alert_cpu_pct, color = "#d62728" }] },
      metrics = [["AWS/EC2", "CPUUtilization", "AutoScalingGroupName", var.asg_name]] } },
      { type = "metric", x = 8, y = 1, width = local.w, height = local.h, properties = {
        title = "Node scaling: ASG instances", region = var.region, period = 60, stat = "Maximum", view = "timeSeries",
        metrics = [
          ["AWS/AutoScaling", "GroupInServiceInstances", "AutoScalingGroupName", var.asg_name],
          [".", "GroupDesiredCapacity", ".", "."],
          [".", "GroupMaxSize", ".", ".", { color = "#7f7f7f" }]
      ] } },
      { type = "metric", x = 16, y = 1, width = local.w, height = local.h, properties = {
        title = "Kubernetes nodes Ready", region = var.region, period = 60, stat = "Maximum", view = "timeSeries",
      metrics = [[local.ns_k3s, "NodesReady", { label = "Ready" }], [".", "NodesTotal", { label = "registered" }]] } },
      { type = "metric", x = 0, y = 7, width = local.w, height = local.h, properties = {
        title = "Database tier: CPU", region = var.region, period = 300, stat = "Average", view = "timeSeries",
        metrics = [for name in ["mysql_primary", "mysql_replica", "clickhouse"] :
      ["AWS/EC2", "CPUUtilization", "InstanceId", var.instance_ids[name], { label = name }]] } },
      { type = "metric", x = 8, y = 7, width = local.w, height = local.h, properties = {
        title       = "MySQL replication lag (s) - alarm at 120", region = var.region, period = 60, stat = "Maximum", view = "timeSeries",
        annotations = { horizontal = [{ label = "alarm", value = 120, color = "#d62728" }] },
      metrics = [[local.ns_db, "ReplicationLagSeconds"]] } },
      { type = "metric", x = 16, y = 7, width = local.w, height = local.h, properties = {
        title = "NAT instance: CPU", region = var.region, period = 300, stat = "Average", view = "timeSeries",
        metrics = [for name in ["nat"] :
      ["AWS/EC2", "CPUUtilization", "InstanceId", var.instance_ids[name], { label = name }]] } },
      { type = "metric", x = 0, y = 13, width = local.w, height = local.h, properties = {
        title = "k3s nodes: memory used (%)", region = var.region, period = 60, stat = "Maximum", view = "timeSeries",
        metrics = [
          [local.ns_k3s, "NodeMemoryUtilizationPercentMax", { label = "busiest node" }],
          [".", "NodeMemoryUtilizationPercentAvg", { label = "average" }],
          [".", "NodeCpuUtilizationPercentMax", { label = "busiest node CPU (%)" }]
      ] } },
      { type = "metric", x = 8, y = 13, width = local.w, height = local.h, properties = {
        title = "Pod restarts (all app pods, cumulative)", region = var.region, period = 60, stat = "Maximum", view = "timeSeries",
      metrics = [[local.ns_k3s, "PodRestartsTotal", { label = "restarts" }]] } },
      { type = "metric", x = 16, y = 13, width = local.w, height = local.h, properties = {
        title = "MySQL: client connections", region = var.region, period = 60, stat = "Maximum", view = "timeSeries",
        metrics = [
          [local.ns_db, "Connections", "Role", "primary", { label = "primary" }],
          ["...", "replica", { label = "replica" }]
      ] } },
      { type = "metric", x = 0, y = 19, width = local.w, height = local.h, properties = {
        title = "Database data disks: used (%)", region = var.region, period = 60, stat = "Maximum", view = "timeSeries",
        metrics = [
          [local.ns_db, "DataDiskUsedPercent", "Role", "primary", { label = "mysql primary" }],
          ["...", "replica", { label = "mysql replica" }],
          ["CI/ClickHouse", "DataDiskUsedPercent", { label = "clickhouse" }]
      ] } },
      { type = "log", x = 8, y = 19, width = 16, height = local.h, properties = {
        title = "Latest database log lines (MySQL error log, ClickHouse)", region = var.region, view = "table",
      query = "SOURCE '${aws_cloudwatch_log_group.db.name}' | fields @timestamp, @logStream, @message | sort @timestamp desc | limit 15" } },
      { type = "alarm", x = 0, y = 25, width = 24, height = 4, properties = {
        title = "Alarms", alarms = [
          aws_cloudwatch_metric_alarm.cpu_high.arn,
          aws_cloudwatch_metric_alarm.alb_5xx.arn,
          aws_cloudwatch_metric_alarm.unhealthy_targets.arn,
          aws_cloudwatch_metric_alarm.p95_latency.arn,
          aws_cloudwatch_metric_alarm.replication_lag.arn,
          aws_cloudwatch_metric_alarm.db_down.arn
      ] } }
    ]
  })
}
