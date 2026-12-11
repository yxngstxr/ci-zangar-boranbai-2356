# Self-hosted MySQL on EC2 vs Amazon RDS for MySQL

The variant requires a **self-hosted** MySQL. This table records what that choice costs
and what it gives, compared with the managed alternative (RDS Multi-AZ), for the report.

Prices: us-east-1 on-demand list prices, 730 h/month; to be re-checked in the AWS Pricing
Calculator in M7 (cost section).

| Aspect | Self-hosted (this project) | Amazon RDS for MySQL, Multi-AZ |
|---|---|---|
| Compute | 2 × t3.micro (primary 1a, replica 1b) ≈ 2 × $7.59 = **$15.18/mo** | db.t3.micro Multi-AZ ≈ **$24.82/mo** |
| Storage | 2 × (10 GB root + 10 GB data) gp3 ≈ **$3.20/mo** | 20 GB gp2 Multi-AZ ≈ **$4.60/mo** |
| Readable replica | yes (async GTID, serves backups) | no: the standby is not readable; a read replica is extra |
| Failover | manual, `scripts/db-failover.sh`: measured **56 s** app downtime | automatic, typically 1–2 min, same endpoint |
| App reconfiguration on failover | DB_URL in the ConfigMap + pod restart | none (DNS endpoint moves) |
| Backups | hourly mysqldump → S3 (7 d lifecycle) + AWS Backup EBS snapshots hourly (7 d) | automated snapshots + PITR (5 min), up to 35 d |
| Restore | measured **1 s** for the current data set (dump → new DB) | snapshot/PITR restore creates a new instance (~10+ min) |
| Patching, OS, MySQL upgrades | ours (dnf, MySQL repo) | managed maintenance window |
| Password policy | `validate_password` component, set by us | parameter group + same component |
| Encryption | encrypted EBS, TLS required for replication | storage encryption, TLS |
| Access | private db subnets, SG only from app subnets, SSM for admin (no SSH) | same network model; no OS access at all |
| Learner Lab fit | works with LabRole, full control | works, but Multi-AZ/size limits apply in the lab |

**Conclusion.** Self-hosting is cheaper (≈ $18 vs ≈ $29/month) and gives a readable replica
for backups, at the price of manual failover (a script and a runbook instead of automatic
DNS failover) and owning patching. Both meet RPO 1 h / RTO 4 h; the measured self-hosted
numbers (RTO ≈ 1 min, RPO 0 with lag 0) are far inside the targets. For a production team
without DBA time, RDS Multi-AZ would be the default choice.
