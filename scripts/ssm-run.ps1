<#
.SYNOPSIS
  Run shell commands on a project VM through SSM Run Command (no SSH, no keys) and print the output.

.EXAMPLE
  .\scripts\ssm-run.ps1 mysql-primary 'hostname' 'ss -tulpn'
  .\scripts\ssm-run.ps1 i-0123456789abcdef0 'uptime'

  The target is an instance id or a role name: nat, mysql-primary, mysql-replica, clickhouse
  (resolved from the Name tag ci-zangar-boranbai-2356-<role>).
#>
param(
    [Parameter(Mandatory = $true, Position = 0)][string]$Target,
    [Parameter(Mandatory = $true, Position = 1, ValueFromRemainingArguments = $true)][string[]]$Commands
)
$ErrorActionPreference = 'Stop'
$prefix = 'ci-zangar-boranbai-2356'

if ($Target -like 'i-*') {
    $id = $Target
} else {
    $id = aws ec2 describe-instances `
        --filters "Name=tag:Name,Values=$prefix-$Target" 'Name=instance-state-name,Values=running' `
        --query 'Reservations[0].Instances[0].InstanceId' --output text
    if (-not $id -or $id -eq 'None') { throw "No running instance named $prefix-$Target" }
}

# Parameters go through a JSON file: no quoting problems in Windows PowerShell 5.1.
$tmp = New-TemporaryFile
[IO.File]::WriteAllText($tmp.FullName, (@{ commands = @($Commands) } | ConvertTo-Json -Compress))
$cmdId = aws ssm send-command --instance-ids $id --document-name AWS-RunShellScript `
    --parameters "file://$($tmp.FullName)" --query Command.CommandId --output text
Remove-Item $tmp

# Output can contain non-ASCII (systemctl prints a bullet): make the AWS CLI and the console use UTF-8.
$env:PYTHONIOENCODING = 'utf-8'
$env:PYTHONUTF8 = '1'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
do {
    Start-Sleep -Seconds 2
    $status = aws ssm get-command-invocation --command-id $cmdId --instance-id $id --query Status --output text 2>$null
} while (-not $status -or $status -in @('Pending', 'InProgress', 'Delayed'))

Write-Host "[$prefix-$Target  $id  $status]" -ForegroundColor Cyan
aws ssm get-command-invocation --command-id $cmdId --instance-id $id --query StandardOutputContent --output text
$err = aws ssm get-command-invocation --command-id $cmdId --instance-id $id --query StandardErrorContent --output text
if ($err.Trim()) { Write-Host $err -ForegroundColor Yellow }
