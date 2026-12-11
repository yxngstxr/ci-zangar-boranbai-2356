variable "prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "app_subnet_ids" {
  type = list(string)
}

variable "app_subnet_cidrs" {
  type = list(string)
}

variable "app_sg_id" {
  type = string
}

variable "instance_profile" {
  type = string
}

variable "k3s_secret_arn" {
  type = string
}

variable "target_group_arn" {
  type = string
}

variable "ingress_nodeport" {
  type = number
}

variable "hpa_cpu_target" {
  type = number
}

variable "node_cpu_target" {
  description = "ASG target-tracking average CPU (%), modest for steady traffic, below the CPU alarm."
  type        = number
  default     = 50
}

variable "k3s_version" {
  type    = string
  default = "v1.33.6+k3s1"
}

variable "server_instance_type" {
  type    = string
  default = "t3.small"
}

variable "agent_instance_type" {
  type    = string
  default = "t3.small"
}

variable "agent_min" {
  type    = number
  default = 2
}

variable "agent_max" {
  type    = number
  default = 4
}
