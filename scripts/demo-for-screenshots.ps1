<#
.SYNOPSIS
  Prints, one block at a time, every terminal output that the report needs as a screenshot.
  Each block has a title with the screenshot file name; press Enter to go to the next block.

.EXAMPLE
  .\scripts\demo-for-screenshots.ps1          # all blocks
  .\scripts\demo-for-screenshots.ps1 -Only s04 # blocks whose file name starts with s04
#>
param([string[]]$Only = @())
$ErrorActionPreference = 'Continue'
$env:PYTHONIOENCODING = 'utf-8'
$p = 'ci-zangar-boranbai-2356'
$alb = (aws elbv2 describe-load-balancers --names "$p-alb" --query 'LoadBalancers[0].DNSName' --output text)
$albArn = (aws elbv2 describe-load-balancers --names "$p-alb" --query 'LoadBalancers[0].LoadBalancerArn' --output text)
$kube = 'export KUBECONFIG=/etc/rancher/k3s/k3s.yaml PATH=/usr/local/bin:$PATH;'

$steps = @(
  @('s03-db-unreachable', 'DB port is not reachable from the public tier, DB VMs have no public IP', {
      .\scripts\ssm-run.ps1 nat 'echo "# DB ports from the PUBLIC tier (NAT instance $(hostname -I)) -> must fail"; for t in 10.18.20.10:3306 10.18.21.10:3306 10.18.20.20:8123; do timeout 3 bash -c "</dev/tcp/${t%:*}/${t#*:}" 2>/dev/null && echo "$t OPEN (BAD)" || echo "$t unreachable (timeout/refused)"; done'
      ''
      Write-Host '# DB instances have no public IP:'
      aws ec2 describe-instances --filters "Name=tag:Name,Values=$p-mysql-*,$p-clickhouse" 'Name=instance-state-name,Values=running' --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,PrivateIpAddress,PublicIpAddress||`none`,Placement.AvailabilityZone]' --output table }),
  @('s03-ss-tulpn', 'Open ports on the DB VMs (ss -tulpn)', {
      .\scripts\ssm-run.ps1 mysql-primary 'ss -tulpn | grep LISTEN'
      .\scripts\ssm-run.ps1 clickhouse 'ss -tulpn | grep LISTEN' }),
  @('s03-systemctl', 'systemctl status on a cluster node and a DB server', {
      # tr: drop the non-ASCII bullet, which the AWS CLI cannot print on a non-UTF-8 Windows console.
      .\scripts\ssm-run.ps1 k3s-server 'systemctl status k3s --no-pager -n 0 | head -n 6 | tr -cd "\11\12\40-\176"'
      .\scripts\ssm-run.ps1 mysql-primary 'systemctl status mysqld --no-pager -n 0 | head -n 6 | tr -cd "\11\12\40-\176"' }),
  @('s04-nodes-zones','Cluster nodes per zone', { .\scripts\ssm-run.ps1 k3s-server "$kube kubectl get nodes -L topology.kubernetes.io/zone" }),
  @('s04-pods-hpa', 'Pods spread over zones + HPA (target 50 %)', {
      .\scripts\ssm-run.ps1 k3s-server "$kube kubectl -n tournaments get pods -o custom-columns=POD:.metadata.name,READY:.status.containerStatuses[0].ready,STATUS:.status.phase,NODE:.spec.nodeName; kubectl get nodes -L topology.kubernetes.io/zone; kubectl -n tournaments get hpa" }),
  @('s04-rollout-history', 'Rolling update history', { .\scripts\ssm-run.ps1 k3s-server "$kube kubectl -n tournaments rollout history deploy/app" }),
  @('s05-listeners', 'ALB listeners (443 HTTPS, 80 redirect) and health check', {
      aws elbv2 describe-listeners --load-balancer-arn $albArn --query 'Listeners[].[Port,Protocol,SslPolicy,DefaultActions[0].Type]' --output table
      $tg = aws elbv2 describe-target-groups --load-balancer-arn $albArn --query 'TargetGroups[0].TargetGroupArn' --output text
      aws elbv2 describe-target-groups --target-group-arns $tg --query 'TargetGroups[0].[HealthCheckPath,HealthCheckIntervalSeconds,HealthyThresholdCount,UnhealthyThresholdCount]' --output table
      aws elbv2 describe-target-health --target-group-arn $tg --query 'TargetHealthDescriptions[].[Target.Id,TargetHealth.State]' --output table }),
  @('s05-scaling-policies', 'Node-level scaling policy (target tracking CPU)', {
      aws autoscaling describe-policies --auto-scaling-group-name "$p-asg-k3s-agents" --query 'ScalingPolicies[].[PolicyName,PolicyType,TargetTrackingConfiguration.TargetValue]' --output table }),
  @('s05-loadtest', 'k6 load test and scaling during the test', { Get-Content docs\evidence\m7-loadtest-scaling.txt }),
  @('s05-self-healing', 'Self-healing: pod kill and node terminate', { Get-Content docs\evidence\m4-self-healing.txt }),
  @('s06-lifecycle', 'S3 lifecycle rules', {
      $b = "$p-files-" + (aws sts get-caller-identity --query Account --output text)
      aws s3api get-bucket-lifecycle-configuration --bucket $b --query 'Rules[].[ID,Filter.Prefix,Status,Transitions[0].Days,Transitions[0].StorageClass,Expiration.Days,NoncurrentVersionExpiration.NoncurrentDays]' --output table }),
  @('s06-presigned', 'Presigned URL works and expires', { Get-Content docs\evidence\m4-presigned-url.txt }),
  @('s07-replication', 'MySQL replication running, lag 0', {
      .\scripts\ssm-run.ps1 mysql-replica 'export HOME=/root; mysql -e "SHOW REPLICA STATUS\G" | grep -E "Source_Host|Replica_IO_Running|Replica_SQL_Running|Seconds_Behind_Source"' }),
  @('s07-roles-denials', 'app_ro / app_rw denied actions', { Get-Content docs\evidence\m3-role-denials.txt }),
  @('s07-weak-password', 'Weak password rejected by the app (min length 12)', {
      $f = Join-Path $env:TEMP 'pw.json'
      Write-Host '# POST /api/admin/check-password  {"password":"short1"}'
      [IO.File]::WriteAllText($f, '{"password":"short1"}')
      curl.exe -sk -X POST "https://$alb/api/admin/check-password" -H 'content-type: application/json' --data-binary "@$f"
      ''
      Write-Host '# POST /api/admin/check-password  {"password":"correct horse battery"}'
      [IO.File]::WriteAllText($f, '{"password":"correct horse battery"}')
      curl.exe -sk -X POST "https://$alb/api/admin/check-password" -H 'content-type: application/json' --data-binary "@$f"
      ''
      Write-Host '# POST /api/admin/check-password  {"password":"CorrectHorse2026"}  (16 chars, no symbol)'
      [IO.File]::WriteAllText($f, '{"password":"CorrectHorse2026"}')
      curl.exe -sk -X POST "https://$alb/api/admin/check-password" -H 'content-type: application/json' --data-binary "@$f"
      ''
      Get-Content docs\evidence\m3-password-policy.txt -TotalCount 20 }),
  @('s07-restore', 'Restore test from the S3 dump (1 s)', { Get-Content docs\evidence\m3-restore-test.txt }),
  @('s07-failover', 'Failover drill (64 s downtime, 0 rows lost)', { Get-Content docs\evidence\m3-failover-drill.txt }),
  @('s09-ecr-scan', 'Images in ECR (immutable git-SHA tags) and tag immutability', {
      aws ecr describe-repositories --repository-names "$p/app" --query 'repositories[0].[repositoryName,imageTagMutability,imageScanningConfiguration.scanOnPush]' --output table
      aws ecr describe-images --repository-name "$p/app" --query 'sort_by(imageDetails,&imagePushedAt)[?imageTags!=`null`].[imageTags[0],imagePushedAt]' --output table
      Write-Host '# Vulnerability scan: Trivy runs in the CI build job and fails the build on fixable HIGH/CRITICAL CVEs (see the Actions screenshot).' }),
  @('s12-alarm-history', 'Alarm fired and resolved (history)', {
      aws cloudwatch describe-alarm-history --alarm-name "$p-alb-5xx" --history-item-type StateUpdate --max-records 6 --query 'AlarmHistoryItems[].[Timestamp,HistorySummary]' --output table
      aws cloudwatch describe-alarm-history --alarm-name "$p-cpu-high" --history-item-type StateUpdate --max-records 6 --query 'AlarmHistoryItems[].[Timestamp,HistorySummary]' --output table }),
  @('s13-zone-drill', 'Zone-failure drill (us-east-1a out)', { Get-Content docs\evidence\m7-zone-failure-drill.txt | Select-Object -First 70 }),
  @('s13-zone-drill-rerun', 'Zone-failure drill repeated: pod rescheduled to us-east-1b', {
      $t = Get-Content docs\evidence\m7-zone-failure-drill-rerun.txt
      $from = ($t | Select-String -SimpleMatch 'FAILURE of us-east-1a').LineNumber - 1
      $to = ($t | Select-String -SimpleMatch '+150s').LineNumber - 2
      $sum = ($t | Select-String -SimpleMatch '## Probe summary').LineNumber - 1
      $t[$from..$to]
      $t[$sum..($sum + 6)] }),
  @('s13-timings','terraform destroy / apply timings', { Get-Content docs\evidence\m7-destroy-apply-timing.txt })
)

foreach ($s in $steps) {
    if ($Only -and -not ($Only | Where-Object { $s[0].StartsWith($_) })) { continue }
    Clear-Host
    Write-Host "=== SCREENSHOT: $($s[0]).png  -  $($s[1]) ===" -ForegroundColor Yellow
    Write-Host ''
    & $s[2]
    Write-Host ''
    Read-Host "Take the screenshot ($($s[0]).png), then press Enter for the next one"
}
