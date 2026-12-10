# An S3 bucket whose settings are managed by Terraform, created with the AWS CLI
# (see bucket.py for why). Settings that every bucket in this project must have
# live here: versioning, encryption at rest, Block Public Access, owner-enforced
# object ownership and a TLS-only bucket policy.

variable "name" {
  type = string
}

variable "region" {
  type = string
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "extra_policy_statements" {
  description = "Additional bucket policy statements (list of objects)."
  type        = list(any)
  default     = []
}

locals {
  # Tag values must not contain spaces: the provisioner passes one string that bucket.py splits.
  tag_args = join(" ", [for k, v in var.tags : "${k}=${v}"])
}

resource "terraform_data" "bucket" {
  input = { name = var.name, region = var.region }

  # No shell in between (works the same on Windows and on the Linux CI runner):
  # the interpreter list runs python directly and gets the command as one argument.
  provisioner "local-exec" {
    interpreter = ["python", "${abspath(path.module)}/bucket.py"]
    command     = "create ${self.input.name} ${self.input.region} ${local.tag_args}"
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["python", "${abspath(path.module)}/bucket.py"]
    command     = "destroy ${self.input.name} ${self.input.region}"
  }
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = terraform_data.bucket.output.name
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket                  = terraform_data.bucket.output.name
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = terraform_data.bucket.output.name
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = terraform_data.bucket.output.name
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_policy" "this" {
  bucket = terraform_data.bucket.output.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = ["arn:aws:s3:::${var.name}", "arn:aws:s3:::${var.name}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }], var.extra_policy_statements)
  })
  depends_on = [aws_s3_bucket_public_access_block.this]
}

output "name" {
  value = terraform_data.bucket.output.name
}

output "arn" {
  value = "arn:aws:s3:::${terraform_data.bucket.output.name}"
}
