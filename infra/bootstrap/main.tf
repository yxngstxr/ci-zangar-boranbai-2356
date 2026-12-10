# One-time bootstrap: the S3 bucket that holds the platform's Terraform state.
# Its own state is local (infra/bootstrap/terraform.tfstate, git-ignored); it holds no secrets.
terraform {
  required_version = ">= 1.10.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "prefix" {
  type    = string
  default = "ci-zangar-boranbai-2356"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = var.prefix, ManagedBy = "terraform" }
  }
}

data "aws_caller_identity" "me" {}

module "state_bucket" {
  source = "../modules/lab_bucket"
  name   = "${var.prefix}-tfstate-${data.aws_caller_identity.me.account_id}"
  region = var.region
  tags   = { Project = var.prefix, Purpose = "terraform-state" }
}

output "backend_bucket" {
  value = module.state_bucket.name
}
