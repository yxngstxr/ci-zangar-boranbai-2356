variable "prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "alert_email" {
  description = "Email for alarm notifications. Empty = no subscription (the SNS topic is still created)."
  type        = string
  default     = ""
}

variable "alert_cpu_pct" {
  description = "CPU alarm threshold (%) for the k3s agent nodes."
  type        = number
}

variable "alert_5xx_per_min" {
  description = "5xx responses per minute that trigger the alarm."
  type        = number
}

variable "log_retention_days" {
  description = "Retention of CloudWatch log groups."
  type        = number
}

variable "asg_name" {
  description = "Name of the k3s agent Auto Scaling group."
  type        = string
}

variable "alb_arn_suffix" {
  type = string
}

variable "target_group_arn_suffix" {
  type = string
}

variable "instance_ids" {
  description = "Instances to chart: name => instance id (database tier, NAT)."
  type        = map(string)
}
