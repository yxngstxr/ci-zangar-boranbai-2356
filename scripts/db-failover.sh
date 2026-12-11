#!/usr/bin/env bash
# MySQL failover / switchover, run from the workstation through SSM (no SSH).
#
#   scripts/db-failover.sh promote <ip>   make the MySQL VM with this private IP the writable
#                                         primary and point the app (ConfigMap DB_URL) at it
#   scripts/db-failover.sh rejoin <ip> <source-ip>
#                                         make the VM <ip> a read-only GTID replica of <source-ip>
#                                         (used to bring the old primary back after a failover)
#
# Topology: primary 10.18.20.10 (us-east-1a), replica 10.18.21.10 (us-east-1b), async GTID
# replication (ADR 0002). Every step prints a UTC timestamp so the drill can be timed.
set -euo pipefail
export PYTHONIOENCODING=utf-8 PYTHONUTF8=1
PREFIX=ci-zangar-boranbai-2356
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ts() { date -u +%H:%M:%SZ; }

# instance id of a running VM of this project by private IP
by_ip() {
  aws ec2 describe-instances --filters "Name=private-ip-address,Values=$1" "Name=tag:Project,Values=$PREFIX" \
    Name=instance-state-name,Values=running --query 'Reservations[0].Instances[0].InstanceId' --output text
}
by_name() {
  aws ec2 describe-instances --filters "Name=tag:Name,Values=$PREFIX-$1" Name=instance-state-name,Values=running \
    --query 'Reservations[0].Instances[0].InstanceId' --output text
}
run() { "$ROOT/scripts/ssm-run.sh" "$@"; }

case "${1:-}" in
promote)
  IP="${2:?usage: db-failover.sh promote <ip>}"
  ID=$(by_ip "$IP"); [ "$ID" != None ] || { echo "no running VM with IP $IP"; exit 1; }
  echo "$(ts) promote $IP ($ID): stop replication, allow writes"
  run "$ID" 'export HOME=/root
mysql -e "STOP REPLICA; RESET REPLICA ALL; SET PERSIST super_read_only = OFF; SET PERSIST read_only = OFF;"
mysql -N -e "SELECT CONCAT(\"read_only=\", @@read_only, \" super_read_only=\", @@super_read_only, \" gtid_executed=\", @@gtid_executed)"'
  echo "$(ts) point the app at $IP and restart the pods"
  run "$(by_name k3s-server)" "export KUBECONFIG=/etc/rancher/k3s/k3s.yaml PATH=/usr/local/bin:\$PATH
kubectl -n tournaments patch configmap app-config --type merge \
  -p '{\"data\":{\"DB_URL\":\"mysql+pymysql://app_rw:\${DB_PASSWORD}@$IP:3306/tournaments\"}}'
kubectl -n tournaments rollout restart deploy/app
kubectl -n tournaments rollout status deploy/app --timeout=240s"
  echo "$(ts) promote done"
  ;;
rejoin)
  IP="${2:?usage: db-failover.sh rejoin <ip> <source-ip>}"; SRC="${3:?source ip}"
  ID=$(by_ip "$IP"); [ "$ID" != None ] || { echo "no running VM with IP $IP"; exit 1; }
  echo "$(ts) rejoin $IP ($ID) as a replica of $SRC"
  # The repl password comes from Secrets Manager on the VM itself (instance role), never from here.
  run "$ID" "export HOME=/root
systemctl start mysqld
R=\$(aws secretsmanager get-secret-value --region us-east-1 --secret-id $PREFIX/db --query SecretString --output text | jq -r .repl)
mysql <<SQL
SET PERSIST super_read_only = ON;
STOP REPLICA; RESET REPLICA ALL;
CHANGE REPLICATION SOURCE TO SOURCE_HOST = '$SRC', SOURCE_PORT = 3306, SOURCE_USER = 'repl',
  SOURCE_PASSWORD = '\$R', SOURCE_AUTO_POSITION = 1, SOURCE_SSL = 1, GET_SOURCE_PUBLIC_KEY = 1;
START REPLICA;
SQL
sleep 5
mysql -e 'SHOW REPLICA STATUS\G' | grep -E 'Source_Host|Running:|Seconds_Behind|Last_.*Error:'"
  echo "$(ts) rejoin done"
  ;;
*) sed -n 2,11p "$0"; exit 1 ;;
esac
