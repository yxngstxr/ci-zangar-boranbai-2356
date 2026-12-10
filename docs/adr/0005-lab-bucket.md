# ADR 0005: Create S3 buckets with the AWS CLI, manage their settings with Terraform

**Status:** accepted · **Context:** AWS Academy Learner Lab

## Context
In the Learner Lab, a service control policy explicitly denies
`s3:GetBucketObjectLockConfiguration`. The Terraform `aws_s3_bucket` resource calls it on
every read, in all provider versions we tested (4.67, 5.60, 5.100, 6.x). So any
`aws_s3_bucket` fails with `AccessDenied ... explicit deny in a service control policy`.

## Decision
Module `infra/modules/lab_bucket`:
- creates and deletes **only the bucket** through `terraform_data` plus a `local-exec`
  that runs `bucket.py`, a thin wrapper around the AWS CLI. The destroy step empties
  every object version first.
- manages **every setting** with normal Terraform resources that do not need the denied call:
  ownership controls, Block Public Access, versioning, SSE, a TLS-only bucket policy and,
  in `storage`, the lifecycle rules.

## Alternatives considered
- Pin an old provider: rejected, because every version we tested calls the denied API.
- Create buckets by hand in the console: rejected, because it is not reproducible with `destroy → apply`.

## Consequences
- (+) Buckets stay in code, and `terraform destroy` removes them.
- (−) Terraform does not detect drift on the bucket itself (it does on its settings).
- (−) `python` and the `aws` CLI must be installed wherever Terraform runs
  (laptop and the CI runner both have them).
- In a normal account we would replace the module with a plain `aws_s3_bucket`.
