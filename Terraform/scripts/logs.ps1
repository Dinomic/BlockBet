# Shows the last lines of a log of a running machine, through SSM (no SSH, nothing to open).
#   .\logs.ps1                      backend of zone a, application log (the default)
#   .\logs.ps1 -Target backend-b    backend of zone b
#   .\logs.ps1 -Target chain        the chain (docker compose logs)
#   .\logs.ps1 -Kind setup          the first-boot script log instead (why a machine did not start)
#   .\logs.ps1 -Lines 500           more lines (default 150)
# Live follow is not possible this way: for that open a session (see the page, section "Logs").
param(
    [ValidateSet('backend-a', 'backend-b', 'chain')][string]$Target = 'backend-a',
    [ValidateSet('app', 'setup')][string]$Kind = 'app',
    [int]$Lines = 150,
    [string]$Match = ''   # optional: keep only lines (and 2 after them) that match this regex, e.g. -Match 'ERROR|Exception'
)

. (Join-Path $PSScriptRoot 'common.ps1')
Confirm-AwsLogin

$outputs = Get-TfOutputs
if (-not ($outputs.PSObject.Properties.Name -contains 'chain_instance_id')) { throw 'The system is not up (run up.ps1).' }

switch ($Target) {
    'backend-a' { $id = [string]$outputs.backend_instance_ids.value.'ap-southeast-1a' }
    'backend-b' { $id = [string]$outputs.backend_instance_ids.value.'ap-southeast-1b' }
    'chain' { $id = [string]$outputs.chain_instance_id.value }
}

if ($Kind -eq 'setup') {
    $log = if ($Target -eq 'chain') { '/var/log/chain-setup.log' } else { '/var/log/backend-setup.log' }
    $command = "tail -n $Lines $log"
}
elseif ($Target -eq 'chain') {
    $command = "cd /opt/chain && docker compose logs --no-color --tail $Lines"
}
else {
    $command = "docker logs --tail $Lines backend 2>&1"
}

if ($Match -ne '') {
    if ($Match -match "[`"'``\\$]") { throw 'Use only letters, digits, | and . in -Match' }
    # Search a big window of the log (not only the last $Lines lines), then show the last $Lines matching lines.
    $wide = $command -replace "--tail $Lines", '--tail 5000' -replace "tail -n $Lines", 'tail -n 5000'
    $command = "( $wide ) | grep -E -A2 '$Match' | tail -n $Lines"
}

Write-Host "== $Target ($id): $command" -ForegroundColor Cyan
$file = Join-Path $env:TEMP ('bb-logs-' + [guid]::NewGuid().ToString('N') + '.json')
try {
    [IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject @{ commands = @($command) } -Compress), (New-Object Text.UTF8Encoding($false)))
    $commandId = ([string](aws ssm send-command --profile $ProfileName --region $Region --instance-ids $id --document-name AWS-RunShellScript --parameters "file://$file" --query Command.CommandId --output text)).Trim()
}
finally {
    Remove-Item -Force $file -ErrorAction SilentlyContinue
}

$status = 'Pending'
for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Seconds 3
    $r = Invoke-Quiet { aws ssm get-command-invocation --no-cli-pager --profile $ProfileName --region $Region --command-id $commandId --instance-id $id --query Status --output text }
    if ($r.Code -eq 0) { $status = ([string]$r.Output).Trim() }
    if ($status -notin @('Pending', 'InProgress', 'Delayed')) { break }
}

# SSM keeps only the first 24000 characters of the output.
aws ssm get-command-invocation --no-cli-pager --profile $ProfileName --region $Region --command-id $commandId --instance-id $id --query StandardOutputContent --output text
if ($status -ne 'Success') {
    Write-Host "Status: $status" -ForegroundColor Yellow
    aws ssm get-command-invocation --no-cli-pager --profile $ProfileName --region $Region --command-id $commandId --instance-id $id --query StandardErrorContent --output text
}
