#!/usr/bin/env bash
# k6 load test from a temporary VM inside the VPC (the home network is not a fair client).
#   scripts/loadtest.sh up      launch the load generator (t3.small, no inbound ports), install k6
#   scripts/loadtest.sh start   start loadtest/k6.js in the background on it (12 min)
#   scripts/loadtest.sh status  k6 progress / result
#   scripts/loadtest.sh down    terminate the VM and delete its security group
set -euo pipefail
export PYTHONIOENCODING=utf-8 PYTHONUTF8=1 MSYS_NO_PATHCONV=1
PREFIX=ci-zangar-boranbai-2356
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
vm() { aws ec2 describe-instances --filters "Name=tag:Name,Values=$PREFIX-loadgen" Name=instance-state-name,Values=pending,running \
  --query 'Reservations[0].Instances[0].InstanceId' --output text; }

case "${1:-}" in
up)
  VPC=$(aws ec2 describe-vpcs --filters "Name=tag:Project,Values=$PREFIX" --query 'Vpcs[0].VpcId' --output text)
  SUBNET=$(aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC" "Name=cidr-block,Values=10.18.10.0/24" --query 'Subnets[0].SubnetId' --output text)
  SG=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=$PREFIX-loadgen-sg" "Name=vpc-id,Values=$VPC" --query 'SecurityGroups[0].GroupId' --output text)
  if [ "$SG" = None ]; then # no inbound rules at all; outbound allowed (NAT -> ALB and the k6 download)
    SG=$(aws ec2 create-security-group --group-name "$PREFIX-loadgen-sg" --description "k6 load generator, no inbound" --vpc-id "$VPC" \
      --tag-specifications "ResourceType=security-group,Tags=[{Key=Project,Value=$PREFIX}]" --query GroupId --output text)
  fi
  AMI=$(aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value --output text)
  ID=$(aws ec2 run-instances --image-id "$AMI" --instance-type t3.small --subnet-id "$SUBNET" --security-group-ids "$SG" \
    --iam-instance-profile Name=LabInstanceProfile --metadata-options HttpTokens=required,HttpPutResponseHopLimit=1 \
    --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$PREFIX-loadgen},{Key=Project,Value=$PREFIX}]" \
    --query 'Instances[0].InstanceId' --output text)
  echo "loadgen $ID launched; waiting for SSM"
  for _ in $(seq 1 40); do
    [ "$(aws ssm describe-instance-information --filters "Key=InstanceIds,Values=$ID" --query 'InstanceInformationList[0].PingStatus' --output text)" = Online ] && break
    sleep 10
  done
  "$ROOT/scripts/ssm-run.sh" "$ID" 'curl -fsSL https://github.com/grafana/k6/releases/download/v0.54.0/k6-v0.54.0-linux-amd64.tar.gz | tar -xz -C /tmp
install -m 0755 /tmp/k6-v0.54.0-linux-amd64/k6 /usr/local/bin/k6 && k6 version'
  ;;
start)
  ID=$(vm); [ "$ID" != None ] || { echo "no loadgen VM: run 'up' first"; exit 1; }
  DNS=$(aws elbv2 describe-load-balancers --names "$PREFIX-alb" --query 'LoadBalancers[0].DNSName' --output text)
  B64=$(base64 -w0 "$ROOT/loadtest/k6.js")
  "$ROOT/scripts/ssm-run.sh" "$ID" "echo $B64 | base64 -d > /tmp/k6.js
nohup env BASE_URL=https://$DNS PEAK_VUS=${PEAK_VUS:-120} k6 run --summary-export /tmp/k6-summary.json /tmp/k6.js > /tmp/k6.out 2>&1 &
sleep 2; echo started \$(date -u +%H:%M:%SZ)"
  ;;
status)
  ID=$(vm); "$ROOT/scripts/ssm-run.sh" "$ID" 'pgrep -x k6 >/dev/null && echo "k6 RUNNING" || echo "k6 finished"; tail -c 2500 /tmp/k6.out'
  ;;
down)
  ID=$(vm)
  [ "$ID" = None ] || { aws ec2 terminate-instances --instance-ids "$ID" >/dev/null; aws ec2 wait instance-terminated --instance-ids "$ID"; }
  SG=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=$PREFIX-loadgen-sg" --query 'SecurityGroups[0].GroupId' --output text)
  [ "$SG" = None ] || aws ec2 delete-security-group --group-id "$SG"
  echo "loadgen removed"
  ;;
*) sed -n 2,7p "$0"; exit 1 ;;
esac
