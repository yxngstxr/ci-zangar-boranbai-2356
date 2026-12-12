# Cost: estimate, actual spend, optimizations

Variant: `monthly_budget_usd = 15`. AWS Budgets is not available in the Learner Lab, so the
budget is enforced by **running the platform only while working** (destroy after every session)
and the lab's own spend counter is the evidence (screenshot in the report).

## 1. Estimate: running 24/7 for one month (us-east-1, on-demand, 730 h)

List prices of December 2026, to be re-checked in the AWS Pricing Calculator (the screenshot of
the calculator with these same lines goes into the report).

| Item | Quantity | Unit price | Per month |
|---|---|---|---|
| EC2 t3.small: k3s server, ClickHouse | 2 | $0.0208/h | $30.37 |
| EC2 t3.small: k3s agents (ASG, min 2, max 4) | 2 | $0.0208/h | $30.37 |
| EC2 t3.micro: MySQL primary + replica | 2 | $0.0104/h | $15.18 |
| EC2 t3.nano: NAT instance | 1 | $0.0052/h | $3.80 |
| Application Load Balancer + ~1 LCU | 1 | $0.0225/h + LCU | $18.00 |
| EBS gp3 (128 GB: roots 8-20 GB, 2 x 10 GB MySQL data) | 128 GB | $0.08/GB | $10.24 |
| AWS Backup snapshots (hourly, 7 days, incremental) | ~20 GB | $0.05/GB | $1.00 |
| CloudWatch custom metrics (23, first 10 free) | 13 | $0.30 | $3.90 |
| CloudWatch alarms (6 + 2 ASG; first 10 free), 2 dashboards (3 free) | | | $0.00 |
| CloudWatch Logs (7-day retention, < 1 GB/month) | 1 GB | $0.50/GB | $0.50 |
| Secrets Manager | 3 | $0.40 | $1.20 |
| S3 (< 1 GB), ECR (< 1 GB), SNS | | | $0.30 |
| Public IPv4 addresses (ALB 2 + NAT 1, $0.005/h each, charged since 2024) | 3 | $3.65 | $10.95 |
| Data transfer out (~10 GB; NAT instance has no per-GB fee) | 10 GB | $0.09/GB | $0.90 |
| **Total** | | | **about $127 / month** (= $0.17 per hour) |

24/7 operation is therefore **8.5 times** the $15 budget. The budget only works with an
on-demand platform: $15 buys about **86 running hours**. The project was built in sessions of
2-6 hours and destroyed between milestones where possible.

## 2. Actual spend

| Source | Value |
|---|---|
| Learner Lab spend counter (screenshot in report section 13) | $1.7 of $50 on 2026-12-12 (the counter is updated with a delay) |
| Cross-check from list prices | hours the stack ran x $0.17 |

The lab counter is the authoritative number; the estimate above is a cross-check.

## 3. Optimizations applied (3 required, 8 done)

| # | Optimization | Saving / effect |
|---|---|---|
| 1 | **One NAT instance (t3.nano) instead of two NAT gateways** ([ADR 0001](adr/0001-single-nat-instance.md)) | NAT gateway = $0.045/h + data fee each: about $66/month for two vs $3.80. Trade-off documented: single point of failure for egress. |
| 2 | **Self-hosted MySQL on t3.micro instead of RDS Multi-AZ** ([comparison](db-self-hosted-vs-rds.md)) | about $18 vs $29/month, and a readable replica for backups |
| 3 | **Destroy after each session** (Terraform rebuild is automated and timed) | 24/7 $127 -> pay only for hours used; the main reason the budget holds |
| 4 | **gp3 instead of gp2** volumes | 20 % cheaper per GB, baseline IOPS included |
| 5 | **S3 lifecycle**: attachments to STANDARD_IA after 30 days, backups expire after 7 days, abort incomplete uploads | storage never grows without bound |
| 6 | **Burstable t3 instances sized to measured load** (k6: 8 pods fit on 2 t3.small nodes; ASG max 4) | no idle large nodes; node scale-in verified 4 -> 2 after load |
| 7 | **Log retention 7 days, 23 custom metrics, 2 dashboards** (free tier covers 10 metrics, 3 dashboards, 10 alarms) | CloudWatch costs about $4.40/month |
| 8 | **No VPC interface endpoints**; one ALB for the whole app; ECR instead of a paid registry | endpoints would add about $7/month each |

Would apply with a real budget: scheduled scale-in of the agent ASG to 1 node outside working
hours, Savings Plans for the always-on DB nodes (up to 30 %), Graviton (t4g) instances (about 20 %
cheaper), S3 Intelligent-Tiering.
