# ADR 0003: k3s server + autoscaled agents, ingress path ALB → Traefik NodePort

**Status:** accepted · **Variant:** cluster `k3s-on-autoscaled-vms`, HPA 50 %, traffic `steady`

## Context
The app tier must run on Kubernetes across two AZs, behind the cloud load balancer, with
pod and node scaling. EKS costs $0.10/h for the control plane alone (~$73/month), far over the
$15 budget, and the variant asks for k3s on autoscaled VMs.

## Decision
- **k3s server** (`t3.small`, fixed IP 10.18.10.10, app-a), tainted
  `CriticalAddonsOnly=true:NoExecute`: it runs only the control plane and add-ons, never the app.
  Secrets encryption at rest (`--secrets-encryption`), servicelb disabled.
- **Agents**: an Auto Scaling Group (min 2 / max 4) over app-a and app-b, built from a
  launch template. At boot each agent reads the join token from Secrets Manager, labels
  itself with `topology.kubernetes.io/zone` from IMDS, and joins.
- **Images**: kubelet `ecr-credential-provider` gets ECR tokens with the node's instance
  role. There is no image-pull Secret and nothing expires on new nodes.
- **Ingress path**: ALB (HTTPS 443) → target group on **NodePort 30080** of every agent →
  Traefik (k3s bundled, 2 replicas spread over zones) → Service → pods. The target group
  health check is `/readyz` through Traefik.
- **Scaling** (steady traffic): pods with HPA at 50 % CPU (min 2, max 8). Nodes with ASG target
  tracking at 50 % average CPU, below the 60 % alarm. No scheduled actions are needed for a flat load.
- **ASG health check = EC2**, not ELB: `/readyz` also checks the DB, so a DB outage must
  not make the ASG recycle every node.
- **Cluster access**: the API (6443) is reachable only inside the app SG. Deploys and `kubectl`
  run on the server through SSM Run Command (`scripts/deploy.sh`, `scripts/ssm-run.*`).

## Alternatives considered
| Option | Why not |
|---|---|
| EKS + AWS Load Balancer Controller | ~$73/month control plane; not the variant |
| k3s fixed 3 nodes | not the variant; no node autoscaling |
| 3-server embedded-etcd HA control plane | +2 VMs; the single server is a documented SPOF for *changes* only: running pods keep serving if it stops |
| Image-pull Secret refreshed by CronJob | ECR tokens expire after 12 h; new nodes could fail to pull |

## Consequences
- (+) Fits the budget. Node loss, zone drain and rolling updates were shown with 0 failed requests.
- (−) The k3s server is a single control-plane node: while it is down, no scheduling or scaling
  happens. Recovery is `terraform apply`. In production we would run 3 servers across AZs.
- (−) k3s has no AWS cloud-controller-manager, so a terminated agent stays as a `NotReady` node
  object until it is deleted (`kubectl delete node`). Its pods are rescheduled anyway. Fix later:
  a small cleanup CronJob or the AWS cloud provider.
- (−) Pods do not rebalance across zones after a drained node returns (no descheduler);
  the next rollout or scale event spreads them again.
