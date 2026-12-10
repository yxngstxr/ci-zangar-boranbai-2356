variable "prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "azs" {
  type = list(string)
}

variable "vpc_cidr" {
  type = string
}

variable "public_subnets" {
  type = list(string)
}

variable "app_subnets" {
  type = list(string)
}

variable "db_subnets" {
  type = list(string)
}

variable "instance_profile" {
  description = "Instance profile for the NAT instance (SSM access)."
  type        = string
}

variable "nat_instance_type" {
  type    = string
  default = "t3.nano"
}
