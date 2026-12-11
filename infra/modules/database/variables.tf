variable "prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "azs" {
  type = list(string)
}

variable "db_subnet_ids" {
  type = list(string)
}

variable "db_subnet_cidrs" {
  type = list(string)
}

variable "app_subnet_cidrs" {
  type = list(string)
}

variable "db_sg_id" {
  type = string
}

variable "clickhouse_sg_id" {
  type = string
}

variable "instance_profile" {
  type = string
}

variable "db_secret_arn" {
  type = string
}

variable "app_secret_arn" {
  type = string
}

variable "bucket_name" {
  type = string
}

variable "backup_retention_days" {
  type = number
}

variable "password_min_length" {
  type = number
}

variable "password_require_symbol" {
  type = bool
}

variable "mysql_instance_type" {
  type    = string
  default = "t3.micro"
}

variable "clickhouse_instance_type" {
  type    = string
  default = "t3.small"
}

variable "mysql_data_gb" {
  type    = number
  default = 10
}
