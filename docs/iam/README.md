# IAM: Learner Lab gap and the least-privilege design

In the Learner Lab we **cannot create IAM roles**. Every instance uses `LabInstanceProfile`
(role `LabRole`), which has broad permissions. This is the documented lab limitation. Below is
what each role would get in a real account. Access keys are never used on servers: everything
goes through the instance profile (IMDSv2 only, hop limit 2 on k3s nodes so pods can reach it).

| Role (real account) | Attached to | Policy | Can do |
|---|---|---|---|
| `ci-zangar-boranbai-2356-k3s-node` | k3s server + agent ASG | [k3s-node-policy.json](k3s-node-policy.json) + `AmazonSSMManagedInstanceCore` | read **only** its `app` and `k3s-token` secrets; pull **only** its ECR repo; read/write **only** `items/*` in its bucket |
| `ci-zangar-boranbai-2356-mysql-node` | MySQL primary/replica | [mysql-node-policy.json](mysql-node-policy.json) + `AmazonSSMManagedInstanceCore` | read **only** the `db` secret; write **only** `backups/mysql/*` |
| `ci-zangar-boranbai-2356-clickhouse-node` | ClickHouse | `GetSecretValue` on `.../app-*` + `AmazonSSMManagedInstanceCore` | read the ClickHouse password |
| `ci-zangar-boranbai-2356-nat` | NAT instance | `AmazonSSMManagedInstanceCore` only | nothing else |
| `ci-zangar-boranbai-2356-backup` | AWS Backup plan | `AWSBackupServiceRolePolicyForBackup` | snapshot the tagged volumes |
| `ci-zangar-boranbai-2356-github-deploy` | GitHub Actions via **OIDC** (`token.actions.githubusercontent.com`, `sub = repo:yxngstxr/ci-zangar-boranbai-2356:ref:refs/heads/main`) | ECR push to its repo, `ssm:SendCommand` on the k3s server only | build and deploy, no long-lived keys |

Gap in the lab: `LabRole` can do much more than these policies, for example read any secret or
bucket in the account. The risk is limited because the lab account holds only this project.
In a real account, the policies above would be Terraform `aws_iam_role` + `aws_iam_role_policy`
resources in the `security` module.
