output "sns_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "app_log_group" {
  value = aws_cloudwatch_log_group.app.name
}

output "dashboards" {
  value = [aws_cloudwatch_dashboard.app.dashboard_name, aws_cloudwatch_dashboard.infra.dashboard_name]
}

output "alarm_names" {
  value = [
    aws_cloudwatch_metric_alarm.cpu_high.alarm_name,
    aws_cloudwatch_metric_alarm.alb_5xx.alarm_name,
    aws_cloudwatch_metric_alarm.unhealthy_targets.alarm_name,
    aws_cloudwatch_metric_alarm.p95_latency.alarm_name,
    aws_cloudwatch_metric_alarm.replication_lag.alarm_name,
    aws_cloudwatch_metric_alarm.db_down.alarm_name,
  ]
}
