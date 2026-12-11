#!/usr/bin/env bash
# Deploy the app to the k3s cluster: scripts/deploy.sh <image-tag>
#
# Runs on the k3s server through SSM Run Command, so the Kubernetes API is never exposed
# and secrets never leave AWS: the server reads them from Secrets Manager with its
# instance role and creates the app-secrets Secret. Fails if the rollout does not
# become ready (readiness probe on /readyz) within the timeout.
set -euo pipefail
export PYTHONIOENCODING=utf-8 PYTHONUTF8=1
TAG="${1:?usage: deploy.sh <image-tag>}"
PREFIX=ci-zangar-boranbai-2356
REGION=us-east-1
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
IMAGE="$ACCOUNT.dkr.ecr.$REGION.amazonaws.com/$PREFIX/app:$TAG"
aws ecr describe-images --repository-name "$PREFIX/app" --image-ids imageTag="$TAG" >/dev/null # tag must exist
SERVER=$(aws ec2 describe-instances --filters "Name=tag:Name,Values=$PREFIX-k3s-server" \
  Name=instance-state-name,Values=running --query 'Reservations[0].Instances[0].InstanceId' --output text)

MANIFESTS=$(for f in "$ROOT"/k8s/*.yaml; do echo "---"; cat "$f"; done | sed -e "s|__IMAGE__|$IMAGE|g" -e "s|__IMAGE_TAG__|$TAG|g")

REMOTE=$(cat <<SCRIPT
set -euo pipefail
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml PATH=/usr/local/bin:\$PATH
S=\$(aws secretsmanager get-secret-value --region $REGION --secret-id $PREFIX/app --query SecretString --output text)
D=\$(mktemp -d); chmod 700 \$D
echo "\$S" | jq -r .SECRET_KEY > \$D/SECRET_KEY
echo "\$S" | jq -r .DB_PASSWORD > \$D/DB_PASSWORD
printf 'clickhouse://analytics:%s@10.18.20.20:8123/tournaments' "\$(echo "\$S" | jq -r .CLICKHOUSE_PASSWORD)" > \$D/CLICKHOUSE_URL
kubectl apply -f - >/dev/null <<'NS'
$(cat "$ROOT/k8s/00-namespace.yaml")
NS
kubectl -n tournaments create secret generic app-secrets --from-file=\$D --dry-run=client -o yaml | kubectl apply -f -
rm -rf \$D
kubectl apply -f - <<'YAML'
$MANIFESTS
YAML
kubectl -n tournaments rollout status deploy/app --timeout=240s
kubectl -n tournaments get pods -o wide
SCRIPT
)

PARAMS=$(python -c 'import json,sys; print(json.dumps({"commands":[sys.stdin.read()],"executionTimeout":["600"]}))' <<<"$REMOTE")
TMP=$(mktemp); echo "$PARAMS" > "$TMP"
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) PFILE="file://$(cygpath -m "$TMP")" ;; *) PFILE="file://$TMP" ;; esac
CMD=$(aws ssm send-command --instance-ids "$SERVER" --document-name AWS-RunShellScript \
  --parameters "$PFILE" --comment "deploy $TAG" --query Command.CommandId --output text)
rm -f "$TMP"
echo "deploying $IMAGE via SSM command $CMD on $SERVER"
while :; do
  sleep 5
  ST=$(aws ssm get-command-invocation --command-id "$CMD" --instance-id "$SERVER" --query Status --output text 2>/dev/null || echo Pending)
  case "$ST" in Pending|InProgress|Delayed) ;; *) break ;; esac
done
aws ssm get-command-invocation --command-id "$CMD" --instance-id "$SERVER" \
  --query '[StandardOutputContent,StandardErrorContent]' --output text
[ "$ST" = "Success" ] || { echo "DEPLOY FAILED ($ST)"; exit 1; }
echo "DEPLOY OK: $TAG"
