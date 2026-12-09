# Takes the whole system down so nothing is billed per hour, and keeps the data first:
#   1. stops the backends and the chain (so the files are consistent)
#   2. saves the chain data to S3 (chain/backup/chain-data.tar.gz) and takes an RDS snapshot
#   3. destroys the prod stack
# The chain and the database are saved at the same moment on purpose: the database holds contract addresses and wallets
# that must exist on the chain. If any save fails, nothing is destroyed.
#   .\down.ps1              asks before destroying
#   .\down.ps1 -Yes         no question (for automation)
#   .\down.ps1 -NoBackup    destroys WITHOUT saving: all accounts, wallets, bets and the chain are lost
param([switch]$Yes, [switch]$NoBackup)

. (Join-Path $PSScriptRoot 'common.ps1')
Confirm-AwsLogin

$outputs = Get-TfOutputs
if (-not ($outputs.PSObject.Properties.Name -contains 'chain_instance_id')) {
    Write-Host 'Nothing is deployed in the prod stack: nothing to take down.'
    return
}

$saved = $false
if ($NoBackup) {
    Write-Host 'WARNING: -NoBackup. Every account, wallet, bet and the whole chain will be lost.' -ForegroundColor Yellow
    Confirm-Step 'Destroy WITHOUT saving the data?' -Yes:$Yes
}
else {
    $chainId = [string]$outputs.chain_instance_id.value
    $backendIds = @($outputs.backend_instance_ids.value.PSObject.Properties | ForEach-Object { [string]$_.Value })

    Write-Host '1/3 Stopping the backends'
    Invoke-SsmCommand $backendIds @('docker stop backend')

    Write-Host '2/3 Stopping the chain and saving its data to S3 (can take a few minutes)'
    $target = "s3://$($global:Bucket)/$ChainBackupKey"
    Invoke-SsmCommand @($chainId) @(
        'set -euo pipefail',
        'cd /opt/chain',
        'docker compose stop',
        "tar czf - -C /data/chain . | aws s3 cp - $target --region $Region --only-show-errors",
        "aws s3 ls $target --region $Region"
    )

    Write-Host '3/3 Taking the database snapshot (can take a few minutes)'
    $snapshotName = $DbIdentifier + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    aws rds create-db-snapshot --profile $ProfileName --region $Region --db-instance-identifier $DbIdentifier --db-snapshot-identifier $snapshotName --query DBSnapshot.Status --output text
    if ($LASTEXITCODE -ne 0) { throw 'create-db-snapshot failed: nothing was destroyed' }
    aws rds wait db-snapshot-available --profile $ProfileName --region $Region --db-snapshot-identifier $snapshotName
    if ($LASTEXITCODE -ne 0) { throw 'The snapshot did not become available: nothing was destroyed' }
    Write-Host "   snapshot $snapshotName is available"
    $saved = $true
}

Invoke-Terraform @('plan', '-destroy', '-var=enable_nat=true', '-out=down.tfplan')
Confirm-Step 'Destroy the whole prod stack now?' -Yes:$Yes
Invoke-Terraform @('apply', 'down.tfplan')

if ($saved) {
    # Keep only the newest snapshot (the one just taken); older ones only cost storage.
    $r = Invoke-Quiet { aws rds describe-db-snapshots --profile $ProfileName --region $Region --snapshot-type manual --query "sort_by(DBSnapshots[?DBInstanceIdentifier=='$DbIdentifier'],&SnapshotCreateTime)[:-1].DBSnapshotIdentifier" --output text }
    if ($r.Code -eq 0) {
        foreach ($old in (([string]::Join(' ', @($r.Output))) -split '\s+' | Where-Object { $_ -and $_ -ne 'None' })) {
            Write-Host "Deleting the older snapshot $old"
            aws rds delete-db-snapshot --profile $ProfileName --region $Region --db-snapshot-identifier $old --query DBSnapshot.Status --output text
        }
    }
}

Write-Host ''
Write-Host 'The system is DOWN. Nothing is billed per hour now.' -ForegroundColor Green
if ($saved) { Write-Host 'The data is saved: run up.ps1 to bring it back as it was.' }
