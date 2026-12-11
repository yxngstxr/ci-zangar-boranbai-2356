# ADR 0006: AWS Backup (not DLM) for scheduled EBS snapshots

**Status:** accepted · **Context:** Learner Lab · **Variant:** RPO 1 h, retention 7 days

## Context
The MySQL data disks need scheduled snapshots with the variant's retention. Amazon
Data Lifecycle Manager needs an execution role trusted by `dlm.amazonaws.com`. In the
Learner Lab we cannot create roles, and `LabRole` does not trust DLM. It does trust
`backup.amazonaws.com`.

## Decision
An **AWS Backup** vault and plan `ci-zangar-boranbai-2356-db-hourly`:
`cron(0 * ? * * *)` (every hour), `delete_after = 7` days. The selection targets
both MySQL data volumes and uses `LabRole`. Verified with an on-demand job
(state `COMPLETED`, see `docs/evidence/`).

## Alternatives considered
- DLM: blocked by the role trust (Learner Lab limitation).
- A cron script calling `ec2 create-snapshot` and deleting old snapshots: works, but it is
  our own code to maintain and monitor, and it runs on the instance it protects.

## Consequences
- (+) Managed schedule, retention, job history and restore from the console. Hourly snapshots meet RPO 1 h.
- (−) A snapshot of a running MySQL is crash-consistent, not application-consistent. InnoDB
  recovers on start. The hourly `mysqldump` (ADR 0002) is the consistent logical copy.
- In a real account, DLM with a dedicated least-privilege role would also be fine.
