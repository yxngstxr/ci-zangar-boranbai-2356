# Every personal-variant value lives in terraform.tfvars (committed, no secrets).

variable "prefix" {
  description = "Resource name prefix from the variant; used in every name and the Project tag."
  type        = string
  validation {
    condition     = can(regex("^ci-[a-z0-9-]+$", var.prefix))
    error_message = "prefix must look like ci-<name>-<digits>."
  }
}

variable "theme" {
  description = "Variant theme, shown as APP_NAME."
  type        = string
}

variable "owner" {
  description = "Student name and ID, shown as APP_OWNER and in the Owner tag."
  type        = string
}

variable "region" {
  description = "AWS region (Learner Lab allows us-east-1 / us-west-2)."
  type        = string
  default     = "us-east-1"
}

variable "azs" {
  description = "Two availability zones."
  type        = list(string)
  validation {
    condition     = length(var.azs) == 2
    error_message = "Exactly two availability zones are required."
  }
}

variable "vpc_cidr" {
  description = "VPC CIDR from the variant."
  type        = string
}

variable "traffic_pattern" {
  description = "steady | spiky | scheduled-peaks: selects the scaling policy."
  type        = string
  validation {
    condition     = contains(["steady", "spiky", "scheduled-peaks"], var.traffic_pattern)
    error_message = "traffic_pattern must be steady, spiky or scheduled-peaks."
  }
}

variable "rpo_minutes" {
  description = "Recovery point objective in minutes; drives snapshot and dump frequency."
  type        = number
}

variable "rto_minutes" {
  description = "Recovery time objective in minutes; restore and failover drills must finish within it."
  type        = number
}

variable "monthly_budget_usd" {
  description = "Monthly budget cap (budget alert; Learner Lab shows the lab spend instead)."
  type        = number
}

variable "db_engine" {
  description = "Self-hosted database engine."
  type        = string
  validation {
    condition     = contains(["mysql", "postgresql"], var.db_engine)
    error_message = "db_engine must be mysql or postgresql."
  }
}

variable "clickhouse_required" {
  description = "Create a self-hosted ClickHouse node in the db tier."
  type        = bool
}

variable "cluster_type" {
  description = "How the Kubernetes cluster is built."
  type        = string
}

variable "hpa_cpu_target" {
  description = "HorizontalPodAutoscaler average CPU utilisation target (%)."
  type        = number
}

variable "password_min_length" {
  description = "Password policy: minimum length."
  type        = number
}

variable "password_require_symbol" {
  description = "Password policy: is a symbol required?"
  type        = bool
}

variable "alert_cpu_pct" {
  description = "CPU alarm threshold (%)."
  type        = number
}

variable "alert_5xx_per_min" {
  description = "5xx errors per minute alarm threshold."
  type        = number
}

variable "backup_retention_days" {
  description = "Snapshot and logical backup retention (days)."
  type        = number
}

variable "alert_email" {
  description = "Email for alarm notifications (SNS subscription must be confirmed)."
  type        = string
  default     = ""
}
