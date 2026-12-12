# Teardown proof: lists what is left of the project after `terraform destroy` (read-only AWS calls).
#   .\scripts\teardown-check.ps1
$p = 'ci-zangar-boranbai-2356'
$env:AWS_DEFAULT_REGION = 'us-east-1'
$tag = "Name=tag:Project,Values=$p"

function Show-Left($title, $result) {
    $text = ($result | Out-String).Trim()
    if (-not $text) { $text = 'none' }
    '{0,-26} {1}' -f $title, ($text -replace '\s+', ' ')
}

"Teardown check for $p, $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))"
Show-Left 'EC2 instances' (aws ec2 describe-instances --filters $tag 'Name=instance-state-name,Values=pending,running,stopping,stopped' --query 'Reservations[].Instances[].InstanceId' --output text)
Show-Left 'EBS volumes' (aws ec2 describe-volumes --filters $tag --query 'Volumes[].VolumeId' --output text)
Show-Left 'EBS snapshots' (aws ec2 describe-snapshots --owner-ids self --query 'Snapshots[].SnapshotId' --output text)
Show-Left 'VPCs' (aws ec2 describe-vpcs --filters $tag --query 'Vpcs[].VpcId' --output text)
Show-Left 'Elastic IPs' (aws ec2 describe-addresses --query 'Addresses[].PublicIp' --output text)
Show-Left 'NAT gateways' (aws ec2 describe-nat-gateways --filter 'Name=state,Values=pending,available' --query 'NatGateways[].NatGatewayId' --output text)
Show-Left 'Load balancers' (aws elbv2 describe-load-balancers --query 'LoadBalancers[].LoadBalancerName' --output text)
Show-Left 'Auto Scaling groups' (aws autoscaling describe-auto-scaling-groups --query 'AutoScalingGroups[].AutoScalingGroupName' --output text)
Show-Left 'Launch templates' (aws ec2 describe-launch-templates --query 'LaunchTemplates[].LaunchTemplateName' --output text)
Show-Left 'ECR repositories' (aws ecr describe-repositories --query 'repositories[].repositoryName' --output text)
Show-Left 'Secrets' (aws secretsmanager list-secrets --query 'SecretList[].Name' --output text)
Show-Left 'Backup vaults' (aws backup list-backup-vaults --query 'BackupVaultList[].BackupVaultName' --output text)
Show-Left 'CloudWatch alarms' (aws cloudwatch describe-alarms --query 'MetricAlarms[].AlarmName' --output text)
Show-Left 'Dashboards' (aws cloudwatch list-dashboards --query 'DashboardEntries[].DashboardName' --output text)
Show-Left 'Project log groups' (aws logs describe-log-groups --log-group-name-prefix "/$p" --query 'logGroups[].logGroupName' --output text)
Show-Left 'S3 buckets' (aws s3api list-buckets --query 'Buckets[].Name' --output text)
'The only bucket left is the Terraform state bucket (created by infra/bootstrap, kept on purpose).'
