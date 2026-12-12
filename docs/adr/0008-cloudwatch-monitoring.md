# ADR 0008: CloudWatch dashboards, alarms and logs, fed by a small in-cluster publisher

## Status
Accepted (M6)

## Context
The assignment asks for dashboards (ALB, RED from `/metrics`, nodes, pods/HPA, databases),
at least four alarms with notification, and central logs searchable by `request_id`.
Options: Prometheus + Grafana in the cluster (as in `compose.yaml` for local work), Amazon
Managed Prometheus/Grafana, or CloudWatch. Budget is $15 for the whole project and the
cluster nodes are t3.small (2 GB).

## Decision
- **CloudWatch** for dashboards, alarms and logs: nothing to patch or store, alarms and SNS are
  native, cost is a few dollars at most. Prometheus/Grafana stays as the local-development stack.
- AWS publishes ALB, EC2 and Auto Scaling metrics itself. Three things it cannot see are
  published as custom metrics:
  - **RED + DB state of the app, node/pod/HPA state:** a 1-replica Deployment
    (`k8s/50-observability.yaml`, image = the app image, script in a ConfigMap) scrapes each pod's
    `/metrics` (probe routes excluded), reads nodes, pods and the HPA from the Kubernetes API
    with a read-only ServiceAccount, and calls `put_metric_data` every minute (namespaces
    `CI/App`, `CI/K3s`). Deltas of the Prometheus counters are computed in the publisher.
  - **MySQL replication lag:** a systemd timer on the replica (`mysql-replication-lag`) runs
    `SHOW REPLICA STATUS` as the existing non-root `dbbackup` user and publishes `CI/MySQL`.
    No new credentials; 3600 s is published when replication is stopped.
- **Logs:** Fluent Bit DaemonSet (`k8s/60-fluent-bit.yaml`) tails the app's container logs,
  parses the JSON line and ships it to `/ci-zangar-boranbai-2356/app` (7 days). Every field,
  including `request_id`, is searchable in Logs Insights.
- **Alarms (6):** CPU > 60 % of the agent nodes, ALB 5xx > 10/min, unhealthy targets, p95 latency
  > 1 s, replication lag > 120 s (missing data = breaching), app cannot reach its DB. All notify
  an SNS topic with an email subscription on ALARM and on OK. The address is not in the repo
  (`infra/local.auto.tfvars`, git-ignored).

## Alternatives considered
- Prometheus and Grafana in the cluster: richer queries, but they need memory and storage on 2 GB nodes,
  and monitoring would fail together with the cluster it watches.
- Amazon Managed Prometheus and Grafana: no servers to run, but extra cost and not available in the lab.

## Consequences
- Basic EC2 monitoring has 5-minute resolution, so the CPU alarm needs 5 minutes of load.
- The publisher is a single point of observability: if it stops, charts go flat (the db-down
  alarm treats missing data as OK on purpose; the dashboard shows the gap).
- The SNS topic is not KMS-encrypted (see `.trivyignore`): alarms cannot publish to a topic that
  uses the AWS-managed key.
- DB VMs and the NAT ignore AMI changes (`lifecycle.ignore_changes`) so a new Amazon Linux
  release never replaces running infrastructure during a plan/apply.
