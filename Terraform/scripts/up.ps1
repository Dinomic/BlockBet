# Brings the whole system up: chain, database, 2 backends, load balancer, API Gateway.
#   .\up.ps1          shows the plan and asks before creating anything
#   .\up.ps1 -Yes     no question (for automation)
# If down.ps1 saved data (an RDS snapshot and a chain backup in S3), it is restored. Otherwise a new empty system starts.
# Takes about 15 minutes. It costs money per hour until down.ps1 is run.
param([switch]$Yes)

. (Join-Path $PSScriptRoot 'common.ps1')
Confirm-AwsLogin

$snapshot = Get-LatestSnapshot
$chainBackup = Test-ChainBackup
$extra = @()

if ($snapshot -and $chainBackup) {
    Write-Host "Saved data found: database snapshot '$snapshot' and the chain backup in S3. They will be restored."
    $extra = @("-var=db_snapshot_id=$snapshot")
}
elseif (-not $snapshot -and -not $chainBackup) {
    Write-Host 'No saved data: a NEW, empty system will be created.'
}
else {
    throw ("The saved data is incomplete (database snapshot: $snapshot, chain backup: $chainBackup). Restoring only one of them " +
        "would leave the database and the chain out of step. Run reset-data.ps1 to start from scratch.")
}

Invoke-Terraform (@('plan', '-var=enable_nat=true') + $extra + @('-out=up.tfplan'))
Confirm-Step 'Create the system with this plan?' -Yes:$Yes
Invoke-Terraform @('apply', 'up.tfplan')

$outputs = Get-TfOutputs
$apiUrl = [string]$outputs.api_url.value
$healthUrl = $apiUrl.TrimEnd('/') + '/actuator/health'

Write-Host ''
Write-Host "Waiting for the API to answer: $healthUrl"
$ok = $false
for ($i = 0; $i -lt 60; $i++) {
    $code = (& curl.exe -s -m 10 -o NUL -w '%{http_code}' $healthUrl)
    if ($code -eq '200') { $ok = $true; break }
    Start-Sleep -Seconds 15
}

Write-Host ''
if ($ok) {
    Write-Host 'The system is UP.' -ForegroundColor Green
}
else {
    Write-Host 'The infrastructure exists but the API did not answer 200 within 15 minutes. Check the backends (SSM, /var/log/backend-setup.log).' -ForegroundColor Yellow
}
Write-Host "API URL: $apiUrl"
Write-Host 'It is billed per hour now. Run down.ps1 when you are done.'
