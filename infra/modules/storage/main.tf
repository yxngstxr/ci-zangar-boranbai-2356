# Object storage: one bucket for app attachments (prefix items/, see app/main.py) and
# database backups (prefix backups/). Versioning, SSE, Block Public Access and a
# TLS-only policy come from the lab_bucket module.

data "aws_caller_identity" "me" {}

module "bucket" {
  source = "../lab_bucket"
  name   = "${var.prefix}-files-${data.aws_caller_identity.me.account_id}"
  region = var.region
  tags   = { Project = var.prefix, Purpose = "attachments-and-backups" }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  bucket = module.bucket.name

  # Attachments: older objects move to a cheaper class; old versions expire.
  rule {
    id     = "attachments-tiering"
    status = "Enabled"
    filter {
      prefix = "items/"
    }
    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }
    noncurrent_version_expiration {
      noncurrent_days = var.backup_retention_days
    }
  }

  # Logical backups (mysqldump): kept for the variant's retention, then deleted.
  rule {
    id     = "backups-retention"
    status = "Enabled"
    filter {
      prefix = "backups/"
    }
    expiration {
      days = var.backup_retention_days
    }
    noncurrent_version_expiration {
      noncurrent_days = 1
    }
  }

  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }

  depends_on = [module.bucket]
}
