#!/usr/bin/env bash
# Collect CLI evidence for the report into docs/evidence/m7-*.txt (read-only AWS calls).
#   scripts/collect-evidence.sh network|storage|secrets|lb|iac|all
set -uo pipefail
export MSYS_NO_PATHCONV=1 AWS_DEFAULT_REGION=us-east-1
P=ci-zangar-boranbai-2356
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/docs/evidence"
ACC=$(aws sts get-caller-identity --query Account --output text)
BUCKET="$P-files-$ACC"
VPC=$(aws ec2 describe-vpcs --filters "Name=tag:Project,Values=$P" --query 'Vpcs[0].VpcId' --output text)
hdr() { echo; echo "## $*"; }

network() {
  {
    echo "# Network evidence, VPC $VPC (prefix $P), $(date -u +%FT%TZ)"
    hdr "VPC and subnets: tier, zone, CIDR"
    aws ec2 describe-vpcs --vpc-ids "$VPC" --query 'Vpcs[0].[VpcId,CidrBlock]' --output text
    aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC" --query 'sort_by(Subnets,&CidrBlock)[].[Tags[?Key==`Name`]|[0].Value,AvailabilityZone,CidrBlock,MapPublicIpOnLaunch]' --output text
    hdr "Route tables (destination -> target) per subnet association"
    aws ec2 describe-route-tables --filters "Name=vpc-id,Values=$VPC" --query 'RouteTables[].[Tags[?Key==`Name`]|[0].Value,join(`, `,Routes[].join(``,[DestinationCidrBlock||``,`->`,GatewayId||InstanceId||NetworkInterfaceId||`local`]))]' --output text
    hdr "Security groups: ingress rules (source -> port) - chaining by security-group reference"
    for sg in $(aws ec2 describe-security-groups --filters "Name=vpc-id,Values=$VPC" --query 'SecurityGroups[].GroupId' --output text); do
      aws ec2 describe-security-groups --group-ids "$sg" --query 'SecurityGroups[0].[GroupName]' --output text
      aws ec2 describe-security-group-rules --filters "Name=group-id,Values=$sg" --query 'SecurityGroupRules[?IsEgress==`false`].[IpProtocol,FromPort,ToPort,CidrIpv4,ReferencedGroupInfo.GroupId,Description]' --output text | sed 's/^/    /'
    done
    hdr "Network ACLs (second layer): entries per tier"
    aws ec2 describe-network-acls --filters "Name=vpc-id,Values=$VPC" --query 'NetworkAcls[].[Tags[?Key==`Name`]|[0].Value,length(Associations),join(` | `,Entries[?Egress==`false`].join(`:`,[to_string(RuleNumber),RuleAction,CidrBlock,to_string(PortRange.From||`all`)]))]' --output text
    hdr "DB tier is private: no instance in the db subnets has a public IP"
    aws ec2 describe-instances --filters "Name=vpc-id,Values=$VPC" "Name=tag:Role,Values=mysql-*,clickhouse" --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,PrivateIpAddress,PublicIpAddress||`none`,SubnetId]' --output text
    hdr "No SSH from anywhere: any security-group rule with port 22?"
    aws ec2 describe-security-group-rules --filters "Name=group-id,Values=$(aws ec2 describe-security-groups --filters "Name=vpc-id,Values=$VPC" --query 'SecurityGroups[].GroupId' --output text | tr '\t' ',')" --query 'SecurityGroupRules[?FromPort==`22`]|length(@)' --output text
    hdr "IMDSv2 required on all instances"
    aws ec2 describe-instances --filters "Name=vpc-id,Values=$VPC" Name=instance-state-name,Values=running --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,MetadataOptions.HttpTokens,MetadataOptions.HttpPutResponseHopLimit]' --output text
  } > "$OUT/m7-network.txt" 2>&1
}

storage() {
  {
    echo "# Storage evidence, bucket $BUCKET, $(date -u +%FT%TZ)"
    hdr "Versioning"; aws s3api get-bucket-versioning --bucket "$BUCKET" --output text
    hdr "Block Public Access"; aws s3api get-public-access-block --bucket "$BUCKET" --query PublicAccessBlockConfiguration --output text
    hdr "Default encryption"; aws s3api get-bucket-encryption --bucket "$BUCKET" --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault' --output text
    hdr "Lifecycle rules"; aws s3api get-bucket-lifecycle-configuration --bucket "$BUCKET" --output json
    hdr "Bucket policy (TLS only)"; aws s3api get-bucket-policy --bucket "$BUCKET" --query Policy --output text | python -m json.tool
    hdr "EBS volumes: encrypted, type, size, attached to"
    aws ec2 describe-volumes --filters "Name=attachment.status,Values=attached" --query 'Volumes[].[Encrypted,VolumeType,Size,Attachments[0].Device,Tags[?Key==`Name`]|[0].Value]' --output text | sort
    hdr "Scheduled snapshots: AWS Backup plan"
    aws backup list-backup-plans --query 'BackupPlansList[].[BackupPlanName]' --output text
    aws backup get-backup-plan --backup-plan-id "$(aws backup list-backup-plans --query 'BackupPlansList[0].BackupPlanId' --output text)" --query 'BackupPlan.Rules[].[RuleName,ScheduleExpression,Lifecycle.DeleteAfterDays]' --output text
    aws backup list-recovery-points-by-backup-vault --backup-vault-name "$P-vault" --query 'length(RecoveryPoints)' --output text | sed 's/^/recovery points in the vault: /'
  } > "$OUT/m7-storage.txt" 2>&1
}

secrets() {
  {
    echo "# Secrets and IAM evidence, $(date -u +%FT%TZ)"
    hdr "Secrets in AWS Secrets Manager (names only, never values)"
    aws secretsmanager list-secrets --query 'SecretList[].[Name,Description]' --output text
    hdr "Terraform outputs expose no secret (names of the outputs)"
    (cd "$ROOT/infra" && terraform output -json 2>/dev/null | python -c "import json,sys; print(', '.join(json.load(sys.stdin)))")
    hdr "No secret in user data: launch templates scanned for password-like strings"
    for lt in $(aws ec2 describe-launch-templates --query 'LaunchTemplates[].LaunchTemplateName' --output text); do
      ud=$(aws ec2 describe-launch-template-versions --launch-template-name "$lt" --versions '$Latest' --query 'LaunchTemplateVersions[0].LaunchTemplateData.UserData' --output text | base64 -d 2>/dev/null)
      hits=$(echo "$ud" | grep -ciE "password *= *['\"][^\$'\"]{4,}|secret_key *= *['\"][^\$'\"]{4,}|AKIA[0-9A-Z]{16}|BEGIN (RSA )?PRIVATE KEY")
      echo "$lt: $(echo "$ud" | wc -l) lines, suspicious literals: $hits"
    done
    hdr "No secret in git: gitleaks over the whole history (container)"
    docker run --rm -v "$(cd "$ROOT" && pwd -W 2>/dev/null || pwd):/repo" zricethezav/gitleaks:v8.21.2 detect --source /repo --no-banner --redact 2>&1 | tail -3
    hdr "Instance role used by every node (Learner Lab: LabInstanceProfile)"
    aws ec2 describe-instances --filters Name=instance-state-name,Values=running --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,IamInstanceProfile.Arn]' --output text | sed 's#arn:aws:iam::[0-9]*:##'
    hdr "File permissions of secrets on the DB node (root/service owned, 0400)"
    "$ROOT/scripts/ssm-run.sh" "$(aws ec2 describe-instances --filters "Name=tag:Name,Values=$P-mysql-replica" Name=instance-state-name,Values=running --query 'Reservations[0].Instances[0].InstanceId' --output text)" 'ls -l /root/.my.cnf /etc/mysql-backup.cnf'
  } > "$OUT/m7-secrets.txt" 2>&1
}

lb() {
  {
    echo "# Load balancer and cluster evidence, $(date -u +%FT%TZ)"
    ALB=$(aws elbv2 describe-load-balancers --names "$P-alb" --query 'LoadBalancers[0].LoadBalancerArn' --output text)
    hdr "ALB: zones and scheme"
    aws elbv2 describe-load-balancers --load-balancer-arns "$ALB" --query 'LoadBalancers[0].[Scheme,AvailabilityZones[].ZoneName,SecurityGroups]' --output text
    hdr "Listeners"
    aws elbv2 describe-listeners --load-balancer-arn "$ALB" --query 'Listeners[].[Port,Protocol,SslPolicy,DefaultActions[0].Type]' --output text
    hdr "Target group health check and targets"
    TG=$(aws elbv2 describe-target-groups --load-balancer-arn "$ALB" --query 'TargetGroups[0].TargetGroupArn' --output text)
    aws elbv2 describe-target-groups --target-group-arns "$TG" --query 'TargetGroups[0].[HealthCheckPath,HealthCheckIntervalSeconds,HealthyThresholdCount,UnhealthyThresholdCount]' --output text
    aws elbv2 describe-target-health --target-group-arn "$TG" --query 'TargetHealthDescriptions[].[Target.Id,Target.Port,TargetHealth.State]' --output text
    hdr "Cluster: nodes per zone, pods, HPA, rollout history"
    "$ROOT/scripts/ssm-run.sh" "$(aws ec2 describe-instances --filters "Name=tag:Name,Values=$P-k3s-server" Name=instance-state-name,Values=running --query 'Reservations[0].Instances[0].InstanceId' --output text)" 'export KUBECONFIG=/etc/rancher/k3s/k3s.yaml PATH=/usr/local/bin:$PATH
kubectl get nodes -L topology.kubernetes.io/zone
kubectl -n tournaments get pods -o wide
kubectl -n tournaments get hpa
kubectl -n tournaments rollout history deploy/app | tail -6
kubectl -n tournaments get deploy app -o jsonpath="{.spec.template.spec.containers[0].resources}{\"\n\"}"
kubectl -n tournaments get deploy app -o jsonpath="{.spec.template.spec.topologySpreadConstraints[*].topologyKey}{\"\n\"}"'
  } > "$OUT/m7-lb-cluster.txt" 2>&1
}

iac() {
  {
    echo "# Infrastructure as code evidence, $(date -u +%FT%TZ)"
    hdr "Module tree"
    (cd "$ROOT/infra" && find . -name '*.tf' -not -path './.terraform/*' | sort)
    hdr "Remote state: S3 backend with native locking (use_lockfile)"
    grep -n -A3 'backend "s3"' "$ROOT/infra/versions.tf"
    SB="$P-tfstate-$ACC"
    aws s3api get-bucket-versioning --bucket "$SB" --output text | sed 's/^/state bucket versioning: /'
    aws s3api get-public-access-block --bucket "$SB" --query PublicAccessBlockConfiguration --output text | sed 's/^/state bucket public access block: /'
    aws s3api get-bucket-encryption --bucket "$SB" --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm' --output text | sed 's/^/state bucket encryption: /'
    hdr "terraform fmt -check and validate"
    (cd "$ROOT" && terraform fmt -check -recursive infra && echo "fmt: OK"; terraform -chdir=infra validate -no-color | head -2)
    hdr "variant values in ONE file (no secrets): infra/terraform.tfvars"
    cat "$ROOT/infra/terraform.tfvars"
  } > "$OUT/m7-iac.txt" 2>&1
}

case "${1:-all}" in
  network) network ;; storage) storage ;; secrets) secrets ;; lb) lb ;; iac) iac ;;
  all) network; storage; secrets; lb; iac ;;
  *) sed -n 2,3p "$0" ;;
esac
echo "evidence written to docs/evidence/m7-*.txt"
