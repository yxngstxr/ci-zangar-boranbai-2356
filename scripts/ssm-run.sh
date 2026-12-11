#!/usr/bin/env bash
# Run shell commands on an instance through SSM Run Command (no SSH, no keys) and print the output.
# usage: scripts/ssm-run.sh <instance-id> '<command>' ['<command>' ...]
set -euo pipefail
export PYTHONIOENCODING=utf-8 PYTHONUTF8=1 # Windows console: keep non-ASCII output from crashing the CLI
id="$1"; shift
params=$(python -c 'import json,sys; print(json.dumps({"commands": sys.argv[1:]}))' "$@")
cmd=$(aws ssm send-command --instance-ids "$id" --document-name AWS-RunShellScript \
  --parameters "$params" --query Command.CommandId --output text)
for _ in $(seq 1 120); do
  sleep 3
  st=$(aws ssm get-command-invocation --command-id "$cmd" --instance-id "$id" --query Status --output text 2>/dev/null || true)
  case "$st" in InProgress|Pending|Delayed|"") ;; *) break ;; esac
done
aws ssm get-command-invocation --command-id "$cmd" --instance-id "$id" \
  --query '[StandardOutputContent,StandardErrorContent]' --output text
