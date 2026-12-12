# ADR 0007: CI/CD reaches AWS with lab session credentials in GitHub Secrets

## Status
Accepted (M5)

## Context
The pipeline (`.github/workflows/ci.yml`) must push images to ECR and deploy to the k3s
cluster. The recommended way is GitHub OIDC → an IAM role with a trust policy for this
repository, so no long-lived keys exist anywhere. In AWS Academy Learner Lab the
`voclabs` role cannot create IAM OIDC providers or roles (SCP), so OIDC is impossible.

## Decision
- Store the Learner Lab **session** credentials as repository secrets `AWS_ACCESS_KEY_ID`,
  `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`; `aws-actions/configure-aws-credentials` loads
  them only in the jobs that need AWS (push to ECR, deploy) and only on `main`.
- Pull requests and other branches run every check but never receive AWS credentials.
- The deploy job uses the `production` environment and a `deploy-production` concurrency
  group, so two rollouts never overlap.
- Deploy goes through SSM Run Command on the k3s server (`scripts/deploy.sh`): the Kubernetes
  API is never exposed, and app secrets are read from Secrets Manager inside AWS, not by CI.

## Alternatives considered
- GitHub OIDC with an IAM role: the preferred design, blocked because the lab cannot create the provider or role.
- A self-hosted runner on an instance with `LabInstanceProfile`: no keys in GitHub, but one more VM to pay for
  and patch, and a public repository must not run untrusted pull requests on it.
- Manual deploy from a laptop: no stored keys, but no pipeline and no automatic rollback.

## Consequences
- The credentials expire after ~4 h: after every Start Lab they must be pasted again into the
  repository secrets, otherwise the push/deploy steps fail (the checks still run).
- They are temporary (session token), which limits the damage of a leak; gitleaks in the
  pipeline and the `--redact` output keep them out of the repo and logs.
- In a real account: replace the three secrets with an OIDC role limited to
  `ecr:*` on the app repository, `ssm:SendCommand` on the k3s server and
  `elasticloadbalancing:Describe*` (see `docs/iam/`).
