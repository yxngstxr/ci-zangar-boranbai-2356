#!/usr/bin/env bash
# Post-deploy smoke test through the public ALB: scripts/smoke.sh <expected-image-tag>
# Passes when /readyz is 200 (DB + storage reachable) and /info reports the expected git SHA,
# i.e. the new release really serves traffic. Retries for up to ~2 minutes.
set -euo pipefail
TAG="${1:?usage: smoke.sh <image-tag>}"
PREFIX=ci-zangar-boranbai-2356
DNS=$(aws elbv2 describe-load-balancers --names "$PREFIX-alb" --query 'LoadBalancers[0].DNSName' --output text)
URL="https://$DNS"
echo "smoke test $URL (expect git_sha=$TAG)"
for i in $(seq 1 24); do
  # -k: the ALB certificate is self-signed in the lab (ADR 0004)
  READY=$(curl -sk -m 5 -o /dev/null -w '%{http_code}' "$URL/readyz" || true)
  SHA=$(curl -sk -m 5 "$URL/info" | python3 -c 'import json,sys; print(json.load(sys.stdin)["git_sha"])' 2>/dev/null || true)
  echo "try $i: /readyz=$READY git_sha=$SHA"
  if [ "$READY" = 200 ] && [ "$SHA" = "$TAG" ]; then
    echo "SMOKE OK"
    exit 0
  fi
  sleep 5
done
echo "SMOKE FAILED"
exit 1
