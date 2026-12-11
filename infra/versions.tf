terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }

  # Remote state in S3 with native S3 locking (use_lockfile, Terraform >= 1.10).
  # The bucket is created once by infra/bootstrap. Values are passed at init:
  #   terraform init -backend-config=backend.hcl
  backend "s3" {}
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.prefix
      Theme     = var.theme
      ManagedBy = "terraform"
      Owner     = replace(var.owner, "/[^\\w\\s.:/=+@-]/", "") # tags allow only these characters
    }
  }
}
