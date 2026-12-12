# Sports tournaments platform — `ci-zangar-boranbai-2356`

A production-style cloud platform on **AWS (Learner Lab, us-east-1)** built for the CSS4005 final project:
own VPC, a self-managed k3s cluster on autoscaled VMs, self-hosted MySQL and ClickHouse, HTTPS load balancer,
CI/CD with security gates, monitoring, backups and tested failure drills. Everything is code.

**[Demo video](https://youtu.be/nFI5CdSjS2o)** · **[Report (PDF)](REPORT.pdf)** · [Decision records](docs/adr) · [Raw evidence](docs/evidence)

> The platform is torn down after the demo (no running cost). It can be rebuilt with the steps below.

![Architecture](docs/diagrams/architecture.png)

The application itself (a small FastAPI service from the course `campus-app` template) stores sports tournaments
in MySQL, their attachments in S3 and write events in ClickHouse. The work of this project is the platform around it.

## What is inside

| Area | Solution |
|---|---|
| Network | VPC 10.18.0.0/16, 6 subnets in 2 zones, one NAT instance, security groups + NACL, no SSH (SSM only) |
| Compute | k3s server + agent Auto Scaling group (2-4), HPA 2-8 pods at 50 % CPU |
| Entry | Application Load Balancer, HTTPS (TLS 1.3), HTTP redirects to HTTPS |
| Data | MySQL 8.4 primary + replica, ClickHouse, S3 (versioned, private, lifecycle) |
| Secrets | AWS Secrets Manager, nothing secret in git or images |
| Delivery | GitHub Actions: tests, gitleaks, Trivy, immutable image tags, deploy with automatic rollback |
| Observability | CloudWatch dashboards, 6 alarms with e-mail, central logs, request-id tracing |
| IaC | Terraform modules, remote state in S3 with locking |

## Measured results

| Test | Result | Evidence |
|---|---|---|
| Load test (k6) | 161,326 requests, 0 failed, p95 109 ms, pods 2 → 8 → 2 | [m7-loadtest-scaling.txt](docs/evidence/m7-loadtest-scaling.txt) |
| Database failover | 64 s downtime, 0 rows lost | [m3-failover-drill.txt](docs/evidence/m3-failover-drill.txt) |
| Restore from backup | 1 s, checksums identical | [m3-restore-test.txt](docs/evidence/m3-restore-test.txt) |
| Zone failure | 29 of 496 requests failed, recovered in 67 s | [m7-zone-failure-drill.txt](docs/evidence/m7-zone-failure-drill.txt) |
| Full rebuild | destroy 4 min 47 s, apply 2 min 53 s (123 resources) | [timings](docs/evidence/m7-destroy-apply-timing.txt) |
| Cost | about $127/month if left running; destroyed when not in use | [cost.md](docs/cost.md) |

## Deploy it yourself

Needs Terraform, AWS CLI and credentials of an AWS account (in the Learner Lab: *AWS Details* into `~/.aws/credentials`).

```bash
# 1. once: the bucket for the Terraform state
terraform -chdir=infra/bootstrap init
terraform -chdir=infra/bootstrap apply

# 2. the platform (put your bucket name into backend.hcl)
cp infra/backend.hcl.example infra/backend.hcl
terraform -chdir=infra init -backend-config=backend.hcl
terraform -chdir=infra apply

# 3. the application: set the GitHub secrets AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY,
#    AWS_SESSION_TOKEN, then push a commit (or "Re-run all jobs" of the last "ci" run on main):
#    the pipeline builds, pushes and deploys the image

# 4. open it
terraform -chdir=infra output -raw alb_url

# 5. remove everything and check that nothing is left
terraform -chdir=infra destroy
pwsh scripts/teardown-check.ps1
```

Variant values are in one file, [infra/terraform.tfvars](infra/terraform.tfvars). The scripts and manifests use the
resource prefix and the private database addresses of this variant.

## Operations

| Task | Command |
|---|---|
| Deploy an image tag | `scripts/deploy.sh <tag>` |
| Roll back | `scripts/rollback.sh` |
| Promote the replica / rejoin the old primary | `scripts/db-failover.sh promote <ip>` / `rejoin <ip> <source-ip>` |
| Run a command on a VM without SSH | `scripts/ssm-run.ps1 <role> '<command>'` |
| Load test | `scripts/loadtest.sh` |

## Personal variant

| Field | Value |
|---|---|
| theme | Sports tournaments |
| vpc_cidr | 10.18.0.0/16: public 10.18.0-1.0/24, app 10.18.10-11.0/24, db 10.18.20-21.0/24 |
| traffic_pattern | steady |
| rpo / rto | 1 h / 4 h |
| monthly_budget_usd | 15 |
| db_engine / clickhouse | MySQL, self-hosted / yes |
| cluster | k3s on autoscaled VMs |
| password policy | min 12, symbol not required |
| alarms | CPU > 60 %, 5xx > 10 per minute |
| backup retention | 7 days (AWS Backup + S3 lifecycle) |

## What I learned

- Lab limits shape the design: no IAM role creation (all VMs use the lab profile), session keys that change every
  session (CI secrets must be refreshed), services that are blocked and need a documented workaround.
- The hard part is how the pieces connect: network rules, bootstrap scripts, secrets and the deploy pipeline all
  have to agree, and a small mismatch (a version, a line ending, one rule) stops the whole chain.
- With more budget: managed database or a three-node cluster, two NAT gateways, a highly available control plane,
  OIDC for CI and a real certificate with a domain.

## Repository layout

```
app/          the service           infra/     Terraform (bootstrap + modules)
k8s/          Kubernetes manifests  scripts/   deploy, rollback, drills, checks
loadtest/     k6 scenario           tests/     pytest, password-policy gate
docs/         ADRs, evidence, screenshots, cost, IAM design
```

Run the application locally: `cp .env.example .env`, then `docker compose --profile mysql up --build`
(details are in [.env.example](.env.example)); tests: `make venv && make test && make lint`.
