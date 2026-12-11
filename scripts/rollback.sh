#!/usr/bin/env bash
# Roll the app back to the previous Deployment revision (kubectl rollout undo) through SSM.
#   scripts/rollback.sh            undo the last rollout
#   scripts/rollback.sh <tag>      deploy a specific, already-pushed image tag instead
# Used by the pipeline when the post-deploy smoke test fails, and by hand.
set -euo pipefail
export PYTHONIOENCODING=utf-8 PYTHONUTF8=1
PREFIX=ci-zangar-boranbai-2356
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [ -n "${1:-}" ]; then
  exec "$ROOT/scripts/deploy.sh" "$1"
fi

SERVER=$(aws ec2 describe-instances --filters "Name=tag:Name,Values=$PREFIX-k3s-server" \
  Name=instance-state-name,Values=running --query 'Reservations[0].Instances[0].InstanceId' --output text)
echo "rolling back deploy/app on $SERVER"
"$ROOT/scripts/ssm-run.sh" "$SERVER" 'export KUBECONFIG=/etc/rancher/k3s/k3s.yaml PATH=/usr/local/bin:$PATH
kubectl -n tournaments rollout undo deploy/app
kubectl -n tournaments rollout status deploy/app --timeout=240s
kubectl -n tournaments rollout history deploy/app | tail -4
kubectl -n tournaments get deploy app -o jsonpath="{.spec.template.spec.containers[0].image}{\"\n\"}"'
