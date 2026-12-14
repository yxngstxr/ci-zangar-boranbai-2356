# CSS4005 Final Project Report

Every claim below points to a file in the repository (`docs/evidence/*.txt` = raw command output) or to a
screenshot in `docs/screenshots/` (resource prefix `ci-zangar-boranbai-2356` visible in each).

## 0. Cover

| | |
|---|---|
| Student | Zangar Boranbai, s23067958 |
| Course / stream | CSS4005-ENG-1 |
| Track | AWS Learner Lab (account 758358555496) |
| Region / zones | us-east-1, zones us-east-1a and us-east-1b |
| Repository | https://github.com/yxngstxr/ci-zangar-boranbai-2356 (public) |
| Demo video | https://youtu.be/nFI5CdSjS2o |
| Submission date | 2026-12-14 |

Theme: **Sports tournaments** — a FastAPI app to manage tournaments and matches, MySQL for data,
ClickHouse for analytics, files in S3.

## 1. Variant applied

| Field | My value | Where it is applied |
|---|---|---|
| theme | Sports tournaments | `infra/terraform.tfvars`, `APP_NAME` in `k8s/10-configmap.yaml` |
| resource_prefix | `ci-zangar-boranbai-2356` | every resource name + tag `Project` ([evidence](docs/evidence/m7-network.txt)) |
| vpc_cidr | 10.18.0.0/16 | VPC and subnet plan, section 3 |
| traffic_pattern | steady | scaling policy section 5: small fixed floor (2 nodes, 2 pods), scale out on CPU only |
| rpo | 1 h | hourly AWS Backup snapshots + hourly `mysqldump` to S3, section 7 |
| rto | 4 h | restore test 1 s, failover drill 64 s, section 7 |
| monthly_budget_usd | 15 | `docs/cost.md`; lab spend counter screenshot, section 13 |
| db_engine | MySQL 8.4, self-hosted primary + replica | `infra/modules/database` |
| clickhouse_required | yes | ClickHouse VM 10.18.20.20, `app/analytics.py` |
| cluster | k3s on autoscaled VMs | `infra/modules/cluster`, ADR 0003 |
| hpa_cpu_target | 50 % | `k8s/40-hpa-pdb.yaml` |
| password_min_length | 12 | DB policy, `app/security.py`, `tests/test_policy.py` (CI gate) |
| password_require_symbol | false | same three places |
| alert_cpu_pct | 60 | alarm `ci-zangar-boranbai-2356-cpu-high` |
| alert_5xx_per_min | 10 | alarm `ci-zangar-boranbai-2356-alb-5xx` |
| backup_retention_days | 7 | AWS Backup `delete_after`, S3 lifecycle `backups/` |

All values live in one file, [infra/terraform.tfvars](infra/terraform.tfvars) (no secrets in it).

## 2. Architecture

### 2.1 Diagram

![Architecture](docs/diagrams/architecture.png)

Source: [docs/diagrams/architecture.svg](docs/diagrams/architecture.svg). Users reach the ALB over HTTPS
(public subnets). The ALB forwards to the k3s nodes' NodePort 30080 (app subnets, private). The app talks
to MySQL (3306) and ClickHouse (8123) in the db subnets, which have no public IP and are protected by
security groups and a NACL. Private subnets reach the internet only through one NAT instance.

### 2.2 Shared responsibility

| Layer | AWS | Me |
|---|---|---|
| Hardware, hypervisor, regions, AZ power/network | yes | |
| VPC, ALB, S3, ECR, Secrets Manager, CloudWatch, SNS (managed services) | operates them | configure them (policies, BPA, retention, alarms) |
| EC2 guest OS (Amazon Linux 2023) | publishes AMI | patching, hardening, open ports, non-root services |
| k3s cluster | nothing | build, upgrade, scale, RBAC, manifests |
| **Database** (self-hosted MySQL + ClickHouse on EC2) | only the VM and disk | install, config, replication, backups, restore, failover, patching, monitoring. With RDS, AWS would do most of this. Comparison and cost in [docs/db-self-hosted-vs-rds.md](docs/db-self-hosted-vs-rds.md) |
| Application code and its dependencies | | all (CI runs pip-audit, Trivy, gitleaks) |
| Data and access control | | all (IAM least privilege design, secrets, encryption choices) |

### 2.3 Architecture Decision Records

Eight ADRs in [docs/adr](docs/adr). Each follows Context → Decision → Alternatives → Consequences.

| ADR | Decision | Main alternative rejected |
|---|---|---|
| [0001](docs/adr/0001-single-nat-instance.md) | one `t3.nano` NAT instance | 2 NAT gateways ($66/month > budget) |
| [0002](docs/adr/0002-mysql-async-gtid-replication.md) | asynchronous GTID replication, replica promoted by script | group replication / semi-sync (more RAM, more risk on t3.micro) |
| [0003](docs/adr/0003-k3s-autoscaled-agents-ingress-path.md) | k3s server + agents in an ASG, ALB → NodePort → Traefik | EKS (control plane $73/month, not in lab) |
| [0004](docs/adr/0004-tls-self-signed.md) | self-signed cert imported into ACM | ACM public cert (needs a domain) |
| [0005](docs/adr/0005-lab-bucket.md) | one S3 bucket with prefixes | several buckets |
| [0006](docs/adr/0006-aws-backup-for-snapshots.md) | AWS Backup for EBS snapshots | DLM (cannot use LabRole) |
| [0007](docs/adr/0007-ci-aws-credentials.md) | lab session credentials in GitHub Secrets | OIDC role (cannot create IAM in the lab) |
| [0008](docs/adr/0008-cloudwatch-monitoring.md) | CloudWatch + publisher pod + Fluent Bit | Prometheus/Grafana stack (RAM on t3.small) |

**Application served through the ALB over HTTPS**

![Application served through the ALB over HTTPS](docs/screenshots/s05-app-browser.png)

## 3. Networking

Evidence: [docs/evidence/m7-network.txt](docs/evidence/m7-network.txt).

| Tier | Zone | CIDR | Route |
|---|---|---|---|
| public-a | us-east-1a | 10.18.0.0/24 | 0.0.0.0/0 → internet gateway |
| public-b | us-east-1b | 10.18.1.0/24 | 0.0.0.0/0 → internet gateway |
| app-a | us-east-1a | 10.18.10.0/24 | 0.0.0.0/0 → NAT instance |
| app-b | us-east-1b | 10.18.11.0/24 | 0.0.0.0/0 → NAT instance |
| db-a | us-east-1a | 10.18.20.0/24 | 0.0.0.0/0 → NAT instance |
| db-b | us-east-1b | 10.18.21.0/24 | 0.0.0.0/0 → NAT instance |

The private route tables also hold the S3 gateway endpoint (free), so S3 traffic does not go through the NAT.

**VPC resource map**

![VPC resource map](docs/screenshots/s03-vpc-map.png)

**Private app route table**

![Private app route table](docs/screenshots/s03-route-tables.png)

### Security groups (rule → source → port → why)

| Security group | Source | Port | Why |
|---|---|---|---|
| alb-sg | 0.0.0.0/0 | 443 | HTTPS from users |
| alb-sg | 0.0.0.0/0 | 80 | only to redirect to HTTPS |
| app-sg (k3s nodes) | alb-sg | 30080 | ALB reaches the NodePort, nothing else is public |
| app-sg | app-sg itself | all | k3s API 6443, kubelet 10250, flannel VXLAN 8472/udp between nodes |
| db-sg (MySQL) | app-sg | 3306 | only the cluster talks to MySQL |
| db-sg | db-sg of the primary ↔ replica | 3306 | replication |
| clickhouse-sg | app-sg | 8123 | only the cluster talks to ClickHouse |
| nat-sg | the four private CIDRs | all | forward private traffic to the internet |

No rule has port 22: remote access is only through SSM Session/Run Command (0 rules, see evidence).

**DB security group inbound rules**

![DB security group inbound rules](docs/screenshots/s03-security-groups.png)

### Second layer: NACL

`nacl-db` allows 3306 and 8123 only from the app subnets (and 3306 between db subnets for replication),
has explicit `deny` for 3306/8123 from everywhere else, and allows ephemeral ports 1024+ for replies.
Why: a security group is stateful and attached to an instance; the NACL is a subnet-level backstop that
still protects the DB if someone later attaches a permissive security group by mistake.

**DB subnets NACL**

![DB subnets NACL](docs/screenshots/s03-nacl.png)

### Evidence: DB port unreachable from the internet and from the public tier

[docs/evidence/m3-db-unreachable.txt](docs/evidence/m3-db-unreachable.txt) and
[m3-open-ports-after.txt](docs/evidence/m3-open-ports-after.txt). The DB VMs have no public IP
(`none` in m7-network.txt), and a connection attempt from outside the app tier times out.


**DB ports unreachable from the public tier, DB VMs without public IP**

![DB ports unreachable from the public tier, DB VMs without public IP](docs/screenshots/s03-db-unreachable.png)

## 4. Compute, Linux and the Kubernetes cluster

**Templates and startup scripts.** Launch templates in `infra/modules/cluster` and `infra/modules/database`;
bootstrap scripts [server.sh.tftpl](infra/modules/cluster/server.sh.tftpl), [mysql.sh.tftpl](infra/modules/database/mysql.sh.tftpl),
[clickhouse.sh.tftpl](infra/modules/database/clickhouse.sh.tftpl). They contain no secrets: passwords are read from
Secrets Manager at boot (section 8). IMDSv2 is required on every instance (`HttpTokens=required`).

**Hardening.** Services run as non-root users (`mysql`, `clickhouse`, `dbbackup`, container uid 10001);
backups and the lag publisher run as the unprivileged `dbbackup` user with a 0400 option file. MySQL's X protocol is
off. `ss -tulpn` after closing ports: MySQL only 3306; ClickHouse only 8123 and 9000
([m3-open-ports-after.txt](docs/evidence/m3-open-ports-after.txt)). No public SSH: access via SSM.
**Finding (fixed):** on the first rebuilt stack `sshd` was listening on port 22 again, although the boot scripts
disable it (no security group or NACL rule allows port 22, so it was not reachable). The scripts now also `mask`
the unit. Re-checked on the next rebuild: `masked`, nothing listens on 22
([m2-systemctl-ss.txt](docs/evidence/m2-systemctl-ss.txt), with `systemctl status` of a cluster node and the DB
servers).

**Finding (fixed):** on that rebuild the NAT instance (t3.nano, 512 MB) ran out of memory during its first `dnf
install`, so the private VMs had no egress. The image enables zram swap, which lives in the same RAM and is used
before the swap file. The swap file now has the higher priority; the replaced NAT instance booted cleanly.

**Services on a cluster node and a DB server**

![systemctl status](docs/screenshots/s03-systemctl.png)

**EC2 instances**

![EC2 instances](docs/screenshots/s04-instances.png)

**Launch template: IMDSv2 and instance profile**

![Launch template: IMDSv2 and instance profile](docs/screenshots/s04-launch-template.png)

**Listening ports on the database VMs**

![Listening ports on the database VMs](docs/screenshots/s03-ss-tulpn.png)

**Cluster.** k3s: one server in app-a, agents in an Auto Scaling group (min 2, max 4) across app-a and app-b,
joined with a token from Secrets Manager. Nodes per zone: see [m7-lb-cluster.txt](docs/evidence/m7-lb-cluster.txt)
(`kubectl get nodes -L topology.kubernetes.io/zone`).


**Nodes per zone**

![Nodes per zone](docs/screenshots/s04-nodes-zones.png)

**Workload** ([k8s/20-deployment.yaml](k8s/20-deployment.yaml)): 2 replicas, requests/limits set, liveness `/healthz` and
readiness `/readyz` probes, `runAsNonRoot`, read-only root filesystem, dropped capabilities, seccomp RuntimeDefault,
`topologySpreadConstraints` by zone (hard) and hostname (soft), PodDisruptionBudget. Service + Traefik Ingress path
in ADR 0003. Non-secret settings come from a ConfigMap (`10-configmap.yaml`); the Secret is created by the
deploy script from Secrets Manager (never in git).

**HPA** target 50 % CPU, 2-8 pods ([k8s/40-hpa-pdb.yaml](k8s/40-hpa-pdb.yaml)).

**Pods, nodes and HPA**

![Pods, nodes and HPA](docs/screenshots/s04-pods-hpa.png)

**Rolling update + rollback.** `maxUnavailable: 0`: no failed requests during a rollout
([m4-rolling-update.txt](docs/evidence/m4-rolling-update.txt)). `kubectl rollout history` and rollback:
[m4-rollback.txt](docs/evidence/m4-rollback.txt), [m5-rollback.txt](docs/evidence/m5-rollback.txt) (`rollback.sh`, 33 s).

**Rollout history**

![Rollout history](docs/screenshots/s04-rollout-history.png)

**Node / zone failure drills.**
- Node drain: [m4-node-drain-drill.txt](docs/evidence/m4-node-drain-drill.txt).
- **Whole zone us-east-1a out** ([m7-zone-failure-drill.txt](docs/evidence/m7-zone-failure-drill.txt)): I stopped the agent VM in us-east-1a and removed that zone's subnet from the node group, while a probe on the k3s server called the public ALB every 0.5 s. Result: 496 requests, 29 not HTTP 200 (5.8 %), all within 67 s (08:24:49-08:25:56Z): 502 while the ALB still sent traffic to the dead target, then 3 s timeouts, then 502 until the health check removed it; afterwards every request was 200 on the 1b nodes. The ASG launched a replacement node in 1b within ~90 s. Finding: pods on the dead node stayed in `Running` for the full 4 min watched, because the default `not-ready` toleration is 300 s. Fix applied afterwards: `tolerationSeconds: 30` in [k8s/20-deployment.yaml](k8s/20-deployment.yaml). After restoring both zones (ASG 1a+1b) the cluster returned to 3 Ready nodes and 2 running app pods. The drill was then repeated on the rebuilt stack with the fix ([m7-zone-failure-drill-rerun.txt](docs/evidence/m7-zone-failure-drill-rerun.txt)): the app pod from us-east-1a was recreated in us-east-1b and `Running` 90 s after the failure; 518 requests to `/api/items`, 33 not HTTP 200 (6.4 %), all within 75 s (19:42:28-19:43:43Z). Limitation: the k3s server and NAT are single instances in 1a, so a real loss of the whole zone would also take the control plane and egress (ADR 0001/0003).

## 5. Load balancing and auto scaling

**ALB:** HTTPS 443 (TLS 1.3 policy `ELBSecurityPolicy-TLS13-1-2-2021-06`), HTTP 80 → 301 to HTTPS, target group = k3s
nodes on 30080, health check `/readyz` every 15 s, healthy threshold 2, unhealthy threshold 3
([m7-lb-cluster.txt](docs/evidence/m7-lb-cluster.txt)).

**ALB listeners**

![ALB listeners](docs/screenshots/s05-alb.png)

**Targets healthy**

![Targets healthy](docs/screenshots/s05-target-group.png)

**Health check settings**

![Health check settings](docs/screenshots/s05-target-group-health.png)

**Listeners, health check and target health (CLI)**

![Listeners, health check and target health (CLI)](docs/screenshots/s05-listeners.png)

**Scaling policy and why it fits `steady` traffic.** Steady load means a small, constant baseline and no need for
scheduled or predictive scaling. Pods: HPA 50 % CPU, floor 2 (one per zone), ceiling 8. Nodes: target-tracking policy
on ASG average CPU 50 %, min 2 / max 4. Scale-in is slow on purpose, so a short dip does not remove capacity.

**ASG target-tracking policy**

![ASG target-tracking policy](docs/screenshots/s05-asg-policy.png)

**Scaling policy (CLI)**

![Scaling policy (CLI)](docs/screenshots/s05-scaling-policies.png)

**ASG activity: scale out and scale in**

![ASG activity: scale out and scale in](docs/screenshots/s05-asg.png)

**Load test** (k6 from a temporary VM inside the VPC, [loadtest/k6.js](loadtest/k6.js)): 12 min, peak 150 VUs on the first run and up to 120 VUs on the rebuilt stack.
Result on the rebuilt stack: 161,326 requests, 0 failed, p95 109 ms, 224 req/s. Pods 2 → 8 → 2 and nodes 2 → 3 (target tracking at 09:14Z) in
[m7-loadtest-scaling.txt](docs/evidence/m7-loadtest-scaling.txt); first run before the rebuild: 164,476 requests, p95 72 ms, scale-in 4 → 2 in
[m6-loadtest-scaling.txt](docs/evidence/m6-loadtest-scaling.txt) and [m6-node-scaling.txt](docs/evidence/m6-node-scaling.txt).


**HPA and node scaling during the k6 test**

![HPA and node scaling during the k6 test](docs/screenshots/s05-loadtest.png)

**Infrastructure dashboard during the tests**

![Infrastructure dashboard during the tests](docs/screenshots/s05-loadtest-dashboard.png)

**Self-healing:** pod kill and node VM terminate (replacement node Ready in about 3 min 10 s), [m4-self-healing.txt](docs/evidence/m4-self-healing.txt).

**Self-healing drill**

![Self-healing drill](docs/screenshots/s05-self-healing.png)

**HTTPS:** self-signed certificate generated by Terraform and imported to ACM (ADR 0004). Browsers warn
because no domain is available in the lab; with a domain the same listener would use an ACM-issued certificate.

## 6. Storage

[docs/evidence/m7-storage.txt](docs/evidence/m7-storage.txt):
- Bucket `ci-zangar-boranbai-2356-files-758358555496`: **versioning enabled**, **Block Public Access all four on**,
  default encryption **AES256**, policy denies non-TLS access.
- Lifecycle JSON: `items/` (the attachments) → STANDARD_IA after 30 days; `backups/` expire after 7 days (= backup_retention_days);
  incomplete multipart uploads aborted after 1 day.
- Presigned URL works and expires: [m4-presigned-url.txt](docs/evidence/m4-presigned-url.txt).
- DB data disks are separate gp3 volumes (10 GB, encrypted) mounted at `/var/lib/mysql`, not the OS disk.
  Snapshot schedule: AWS Backup plan `hourly-ebs-snapshots`, `cron(0 * ? * * *)`, retention 7 days
  ([m3-scheduled-backups.txt](docs/evidence/m3-scheduled-backups.txt)).

An earlier version of the rule used the prefix `attachments/`, which did not match the keys the application writes
(`items/...`). It was corrected and re-applied; the screenshot below and the last section of the evidence file
show the current rules.

**Bucket versioning**

![Bucket versioning](docs/screenshots/s06-s3-properties.png)

**Block Public Access and bucket policy**

![Block Public Access and bucket policy](docs/screenshots/s06-s3-permissions.png)

**Lifecycle rules**

![Lifecycle rules](docs/screenshots/s06-lifecycle.png)

**Presigned URL works, then expires**

![Presigned URL works, then expires](docs/screenshots/s06-presigned.png)

**Encrypted database data volume**

![Encrypted database data volume](docs/screenshots/s06-ebs.png)

**AWS Backup plan**

![AWS Backup plan](docs/screenshots/s06-backup.png)

**Recovery points**

![Recovery points](docs/screenshots/s06-recovery-points.png)

**Hourly MySQL dumps in S3**

![Hourly MySQL dumps in S3](docs/screenshots/s06-s3-backups.png)

## 7. Self-hosted database

- **Engine/versions:** MySQL 8.4 LTS primary (10.18.20.10, us-east-1a) and replica (10.18.21.10, us-east-1b);
  ClickHouse (10.18.20.20). GTID-based asynchronous replication, SSL required
  ([m3-replication.txt](docs/evidence/m3-replication.txt)); replication lag is published to CloudWatch every minute.
- **ClickHouse:** the app writes one event row for every create, update, delete and attachment upload
  (`app/analytics.py`). The app only writes; reports are run with SQL on the database, there is no statistics page
  ([m4-clickhouse-events.txt](docs/evidence/m4-clickhouse-events.txt)).
- **Roles:** `admin` (not used by the app), `app_rw` (SELECT/INSERT/UPDATE/DELETE on `tournaments`), `app_ro`
  (SELECT). The table is created by the boot SQL, so the app needs no DDL rights. Denied actions for each limited
  role: [m3-role-denials.txt](docs/evidence/m3-role-denials.txt) (run from an app pod against the cloud VMs).
- **Password policy:** min length 12, symbol not required: MySQL `validate_password` configured accordingly, `app/security.py`
  and `POST /api/admin/check-password`, CI gate `tests/test_policy.py` (it also checks the settings of the Terraform-generated passwords). A weak password is rejected in all three
  ([m3-password-policy.txt](docs/evidence/m3-password-policy.txt)).
- **Backups and RPO:** hourly EBS snapshots (AWS Backup) + hourly `mysqldump` to S3 from the replica, both kept 7 days.
  Worst-case data loss is under 1 hour, which equals RPO 1 h.
- **Restore test:** latest dump restored into a scratch database in 1 s; row counts and `CHECKSUM TABLE` identical
  ([m3-restore-test.txt](docs/evidence/m3-restore-test.txt)). RTO 4 h is met by a wide margin.
- **Failover drill:** primary stopped, replica promoted by `scripts/db-failover.sh promote`; app downtime 64 s,
  0 rows lost; failback done ([m3-failover-drill.txt](docs/evidence/m3-failover-drill.txt),
  [m3-failback.txt](docs/evidence/m3-failback.txt)).
- **Self-hosted vs managed:** [docs/db-self-hosted-vs-rds.md](docs/db-self-hosted-vs-rds.md). Conclusion: self-hosting is about
  $18/month vs $29 for RDS Multi-AZ, but backups, patching, failover and monitoring become my work. I accept this
  for the budget and the learning goal; in production with a small team I would choose RDS.

**Replication status on the replica**

![Replication status on the replica](docs/screenshots/s07-replication.png)

**Denied actions for the limited roles**

![Denied actions for the limited roles](docs/screenshots/s07-roles-denials.png)

**Password policy rejects weak passwords**

![Password policy rejects weak passwords](docs/screenshots/s07-weak-password.png)

**Restore test**

![Restore test](docs/screenshots/s07-restore.png)

**Failover drill: promotion**

![Failover drill: promotion](docs/screenshots/s07-failover.png)

**Failover drill: writes on the new primary**

![Failover drill: writes on the new primary](docs/screenshots/s07-failover-after.png)

## 8. Identity and secrets

- **Roles.** The lab does not allow creating IAM roles; every VM uses `LabInstanceProfile`. The least-privilege
  design I would apply is in [docs/iam/README.md](docs/iam/README.md): policy JSON for the k3s node, MySQL node,
  ClickHouse node and CI; NAT and backup need only AWS managed policies. Instance profile of every VM: [m7-secrets.txt](docs/evidence/m7-secrets.txt).
- **Secrets** (AWS Secrets Manager): `app` (SECRET_KEY, DB and ClickHouse passwords), `db` (admin, app_rw, app_ro,
  repl, backup), `k3s-token`. Nodes read them at boot with the instance role; the app reads them from files mounted from a
  Kubernetes Secret created at deploy time. Files on the DB node: `/root/.my.cnf` root 0400 and
  `/etc/mysql-backup.cnf` dbbackup 0400.
- **No secret in git / images / user data / Terraform outputs:** gitleaks in CI over full history (green;
  blocked demo run with a fake key), launch templates scanned: 0 suspicious literals, the list of Terraform outputs
  contains no secret ([m7-secrets.txt](docs/evidence/m7-secrets.txt)); image built from source only, Trivy-scanned.
- **Rotation plan.** (1) DB passwords: generate a new value in Secrets Manager, `ALTER USER ... IDENTIFIED BY` on the
  primary (replicates), update the Kubernetes Secret and `kubectl rollout restart`; every 90 days. (2) `SECRET_KEY`:
  rotate with dual-key window, restart pods. (3) k3s token: only at node-pool rebuild. (4) CI credentials: lab session
  keys expire every session; in a real account replace them with an OIDC role (no stored keys). Rotation was not
  automated in this project (stretch goal not done).

**Secrets Manager (values not shown)**

![Secrets Manager (values not shown)](docs/screenshots/s08-secrets.png)

**All VMs managed through SSM, no SSH**

![All VMs managed through SSM, no SSH](docs/screenshots/s08-ssm-nodes.png)

## 9. Containers and CI/CD

- **Image:** multi-stage [Dockerfile](Dockerfile), slim Python base, non-root uid 10001, no build tools in the final stage,
  immutable tags = 12-char git SHA in ECR (scan on push).
- **Pipeline** ([.github/workflows/ci.yml](.github/workflows/ci.yml)): test (ruff, pytest, password-policy gate,
  pip-audit) → secret-scan (gitleaks) → iac (terraform fmt/validate, Trivy config) → build (Trivy image scan, push) →
  deploy (SSM, smoke test, auto rollback). Runs: [m5-pipeline-runs.txt](docs/evidence/m5-pipeline-runs.txt).


**Green pipeline run**

![Green pipeline run](docs/screenshots/s09-green-run.png)

**Run blocked by secret scan**

![Run blocked by secret scan](docs/screenshots/s09-blocked-run.png)

**First run: invalid workflow file**

![First run: invalid workflow file](docs/screenshots/s09-failed-yaml.png)

**gitleaks: no leaks found**

![gitleaks: no leaks found](docs/screenshots/s09-gitleaks-log.png)

**Trivy image scan summary**

![Trivy image scan summary](docs/screenshots/s09-trivy-log.png)

**ECR: immutable tags, scan on push**

![ECR: immutable tags, scan on push](docs/screenshots/s09-ecr-summary.png)

**Images tagged with git SHA**

![Images tagged with git SHA](docs/screenshots/s09-ecr.png)

**ECR repository settings (CLI)**

![ECR repository settings (CLI)](docs/screenshots/s09-ecr-scan.png)

- **Deploy and rollback:** `scripts/deploy.sh` through SSM Run Command on the k3s server; rollback evidence in
  [m5-rollback.txt](docs/evidence/m5-rollback.txt).
- **How CI authenticates:** session credentials from the Learner Lab stored as 3 GitHub Secrets and refreshed after
  each lab start. OIDC would be better (no stored keys) but the lab cannot create the IAM provider and role ([ADR 0007](docs/adr/0007-ci-aws-credentials.md)).

**CI secrets (names only)**

![CI secrets (names only)](docs/screenshots/s09-github-secrets.png)

## 10. Security checks — findings table

| Check | Tool | Finding | Severity | Status |
|---|---|---|---|---|
| Secret scan | gitleaks | no leak in history; test branch with fake AWS key blocked the pipeline | – | clean; control proven |
| Image scan | Trivy | false positive: PEM marker strings in `google/auth/crypt/_python_rsa.pyc` | HIGH (false positive) | accepted: directory skipped in the scan, comment in ci.yml |
| Dependencies | pip-audit | no known vulnerabilities at last run | – | clean |
| IaC scan | Trivy config | AVD-AWS-0053 public ALB | HIGH | accepted: it is the only public entry point, by design |
| IaC scan | Trivy config | AVD-AWS-0104 egress 0.0.0.0/0 | CRITICAL | accepted: private VMs need NAT for ECR/SSM/updates; interface endpoints cost ~$7/month each (budget) |
| IaC scan | Trivy config | AVD-KSV-0109 ConfigMap "secret" | HIGH | false positive: only a `${DB_PASSWORD}` placeholder |
| IaC scan | Trivy config | AVD-AWS-0095 SNS not KMS-encrypted | HIGH | accepted: alarms cannot publish to an AWS-managed-key topic; topic carries only alarm names |
| IaC scan | Trivy config | KSV118 pod seccomp (Fluent Bit) | HIGH | **fixed**: `seccompProfile: RuntimeDefault` |
| Password policy | DB + app + CI test | weak password accepted before the policy was applied | MEDIUM | **fixed**: min 12, enforced in DB, app, CI gate |
| Network review | manual | 3306 reachable from the public tier? | – | no: SG chaining + NACL, 0 SSH rules |
| Network review | manual | single NAT instance is a single point of failure for egress | MEDIUM | accepted (ADR 0001): inbound traffic does not depend on it |
| Storage review | manual | bucket public access, encryption, TLS | – | BPA on, AES256, TLS-only policy |
| IAM review | manual | all VMs use broad `LabRole` | HIGH | accepted: lab limitation; least-privilege JSON written in docs/iam |
| TLS | manual | self-signed certificate (browser warning) | MEDIUM | accepted: no domain in the lab (ADR 0004); TLS 1.3 policy |
| Platform | manual | CI uses stored session keys | MEDIUM | accepted: lab has no OIDC (ADR 0007), keys expire with the session |
| DB exposure | manual | MySQL X protocol listening | LOW | **fixed**: `mysqlx=OFF` |
| Least privilege | manual review | `app_rw` had CREATE, ALTER, INDEX | MEDIUM | **fixed**: DML only, denials re-checked in AWS |
| Hardening | `ss -tulpn` | `sshd` listening on 22 on rebuilt VMs (no rule allows it) | LOW | **fixed** (`systemctl mask`), re-checked in AWS |
| Storage review | manual review | lifecycle prefix did not match attachment keys | LOW | **fixed** (`items/`), re-applied |
| Reliability | boot log | NAT instance out of memory on first boot, private VMs without egress | HIGH | **fixed**: swap file preferred over zram |

[.trivyignore](.trivyignore) holds the accepted IaC findings, each with a justification.

## 11. Infrastructure as Code

- **Modules** (`infra/modules`): network, security, storage (lab_bucket), secrets, database, registry, loadbalancer,
  cluster, monitoring. File list: [m7-iac.txt](docs/evidence/m7-iac.txt).
- **State:** S3 backend with native locking (`use_lockfile`), versioned, encrypted, public access blocked; the state bucket
  is created by `infra/bootstrap` and is never destroyed.
- **CI:** `terraform fmt -check` and `terraform validate` in the `iac` job, then Trivy config.
- **Reproducibility:** `terraform destroy` + `terraform apply` timings in [docs/evidence/timings.txt](docs/evidence/timings.txt):
  Full rebuild on 2026-12-12 (123 resources): `terraform destroy` **4 min 47 s**, `terraform apply` **2 min 53 s**, both exit 0 ([timings](docs/evidence/m7-destroy-apply-timing.txt), [destroy log](docs/evidence/m7-destroy.log), [apply log](docs/evidence/m7-apply.log)). After the apply the ECR repository is empty, so CI builds and pushes the image again and deploys it; the application is then served again through the new ALB. Earlier rebuild of the M2 stack: destroy 1:26, apply 1:30.

**Repository layout**

![Repository layout](docs/screenshots/s11-repo-tree.png)

**destroy / apply timing**

![destroy / apply timing](docs/screenshots/s13-timings.png)

## 12. Monitoring and logging

- **Dashboards** (CloudWatch): `ci-zangar-boranbai-2356-app` (request rate, errors, latency, ALB, pods/HPA, logs) and
  `ci-zangar-boranbai-2356-infra` (ASG CPU and instances, nodes Ready, node memory and CPU, pod restarts, DB CPU,
  MySQL connections, replication lag, data-disk use, NAT CPU, DB logs, alarm state).
- **Alerts (6):** cpu-high (>60 %), alb-5xx (>10 per min), unhealthy-targets, p95-latency (>1 s), mysql-replication-lag
  (>120 s), db-unreachable-from-app. Notification: SNS e-mail topic (subscription confirmed, alarm e-mails received;
  firing and recovery are also shown in CloudWatch alarm history).
- **Firing and resolving (after the rebuild):** [m7-alarm-drill.txt](docs/evidence/m7-alarm-drill.txt): MySQL stopped 5 min on the primary and CPU burn on the agents.
  cpu-high, db-unreachable-from-app, alb-5xx, mysql-replication-lag and unhealthy-targets all went OK → ALARM and back to OK
  (alarm History shows each transition; cpu-high also fired under the k6 load at 09:16Z). During the outage the ALB returned 503 for
  the requests that hit unready pods. Earlier drills: [m6-alarm-cpu.txt](docs/evidence/m6-alarm-cpu.txt), [m6-alarm-db-outage.txt](docs/evidence/m6-alarm-db-outage.txt).
- **Centralized logs:** Fluent Bit DaemonSet → `/ci-zangar-boranbai-2356/app`; CloudWatch agent on DB VMs → `/ci-zangar-boranbai-2356/db`
  (MySQL error and slow logs, ClickHouse logs). Saved Logs Insights queries are created by Terraform
  (`follow-one-request-id`, `app-errors-5xx`, `slowest-routes`, `database-errors`). Following one `request_id`
  through the system: [m6-logs-insights.txt](docs/evidence/m6-logs-insights.txt).


**Application dashboard**

![Application dashboard](docs/screenshots/s12-dashboard-app.png)

**Infrastructure dashboard**

![Infrastructure dashboard](docs/screenshots/s12-dashboard-infra.png)

**Alarms**

![Alarms](docs/screenshots/s12-alarms.png)

**alb-5xx alarm history: OK -> ALARM -> OK**

![alb-5xx alarm history: OK -> ALARM -> OK](docs/screenshots/s12-alarm-detail.png)

**Alarm transitions (CLI)**

![Alarm transitions (CLI)](docs/screenshots/s12-alarm-history.png)

**SNS e-mail subscription (address blurred)**

![SNS e-mail subscription (address blurred)](docs/screenshots/s12-sns.png)

**Alarm e-mail received**

![Alarm e-mail received](docs/screenshots/s12-alarm-email.png)

**Application log group**

![Application log group](docs/screenshots/s12-log-groups.png)

**Database log group**

![Database log group](docs/screenshots/s12-log-groups-db.png)

**Saved Logs Insights queries**

![Saved Logs Insights queries](docs/screenshots/s12-saved-queries.png)

**Following one request_id**

![Following one request_id](docs/screenshots/s12-logs-request-id.png)

## 13. High availability, Well-Architected and cost

**Zone-failure drill results:** see section 4, [m7-zone-failure-drill.txt](docs/evidence/m7-zone-failure-drill.txt)
(first run) and [m7-zone-failure-drill-rerun.txt](docs/evidence/m7-zone-failure-drill-rerun.txt) (with the fix).
Known single points: the k3s control-plane server, the NAT instance and the MySQL primary are single instances (the
replica and a documented promote procedure cover the DB; the others are accepted for budget reasons, ADR 0001/0003).

**Zone-failure drill**

![Zone-failure drill](docs/screenshots/s13-zone-drill.png)

**Repeated drill: the pod is rescheduled to us-east-1b**

![Repeated zone-failure drill](docs/screenshots/s13-zone-drill-rerun.png)

### Well-Architected review

| Pillar | Assessment and evidence |
|---|---|
| Operational excellence | Everything is code (Terraform, manifests, scripts); CI/CD with smoke test and automatic rollback; runbook scripts for failover and rollback; drills recorded in `docs/evidence`. |
| Security | Private app and DB tiers, SG chaining plus NACL, no SSH, IMDSv2, secrets in Secrets Manager, scans in CI, encryption at rest (S3, EBS) and in transit (TLS). Gaps: broad LabRole, self-signed cert. |
| Reliability | Two zones, ALB health checks, HPA and ASG self-healing, replica with promote drill (64 s, 0 rows lost), hourly backups with a timed restore, zone-failure drill. Gaps: single NAT/server/primary. |
| Performance efficiency | Right-sized t3 nodes; k6 161,326 requests, 0 failed, p95 109 ms; scaling from measured CPU; ClickHouse for analytics instead of loading MySQL. |
| Cost optimization | $15 budget vs ~$127/month if left on: destroy after each session, NAT instance, self-hosted DB, gp3, lifecycle rules (docs/cost.md). |
| Sustainability | Burstable small instances, scale-in after load, destroy when idle, 7-day log retention. |

### Cost

Full table, estimate for a 24/7 month, and 8 optimizations: [docs/cost.md](docs/cost.md). Summary: about **$127/month**
(≈ $0.17/hour) if left running 24/7, so the $15 budget allows about 86 running hours; the platform was therefore created
and destroyed on demand. The budget alert is not available in the Learner Lab; the lab spend counter is shown instead.


**AWS Pricing Calculator: $128.05 per month if run 24/7**

![AWS Pricing Calculator estimate](docs/screenshots/s13-pricing-calculator.png)

**Learner Lab spend counter**

![Learner Lab spend counter](docs/screenshots/s13-lab-spend.png)

### Teardown proof

After the demo video the platform was removed, rebuilt once to verify the last fixes, and removed again with `terraform destroy` on 2026-12-12 (UTC):
**123 resources destroyed, exit code 0** ([teardown-destroy.log](docs/evidence/teardown-destroy.log)). A read-only check
([scripts/teardown-check.ps1](scripts/teardown-check.ps1), output in [teardown-check.txt](docs/evidence/teardown-check.txt))
then found no instances, volumes, snapshots, VPC, load balancer, registry, secrets, backup vault, alarms or log groups of
the project. The only remaining object is the Terraform state bucket, created by `infra/bootstrap` and kept on purpose
so that the platform can be rebuilt with `terraform apply`.

**Teardown check: nothing left**

![Teardown check: nothing left](docs/screenshots/s13-teardown-empty.png)

## 14. Reflection

**Hardest problem.** The hardest part was the Learner Lab restrictions. Every new session I had to update the secret
access keys again. Implementing the project itself and understanding the infrastructure and how its parts are connected
was also difficult. With limited access it was hard to build some things, and because of the restrictions there were many
errors where parts of the project did not fit together: a version or the logic did not match.

**What I would do differently / next.** Use RDS or a three-node replicated MySQL for the primary, two NAT gateways
(or VPC endpoints) and a highly available control plane in a real account; replace the stored CI keys by OIDC;
use an ACM certificate with a domain; automate secret rotation.

**Sources and tools used (including AI).** AWS, Terraform, k3s, MySQL, ClickHouse and CloudWatch documentation;
course materials. **AI assistant:** Claude (Anthropic) via Claude Code was used as a pair-programming assistant: it wrote
and edited Terraform, shell scripts, Kubernetes manifests, CI workflow and documentation under my direction, and ran the
drills with me. I chose the design decisions, started the lab, supplied credentials myself (the assistant never handled
secret values), reviewed the changes and I can explain every file. All evidence files are raw output of commands run in
my lab account.
