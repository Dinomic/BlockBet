# Deletes the saved data (every manual RDS snapshot of the database and the chain backup in S3), so the next
# up.ps1 starts a NEW, empty system. Use it to start from scratch, or when the saved data is incomplete.
param([switch]$Yes)

. (Join-Path $PSScriptRoot 'common.ps1')
Confirm-AwsLogin

Write-Host 'This permanently deletes the saved database snapshots and the chain backup.' -ForegroundColor Yellow
Confirm-Step 'Delete the saved data?' -Yes:$Yes

$r = Invoke-Quiet { aws rds describe-db-snapshots --profile $ProfileName --region $Region --snapshot-type manual --query "DBSnapshots[?DBInstanceIdentifier=='$DbIdentifier'].DBSnapshotIdentifier" --output text }
if ($r.Code -eq 0) {
    foreach ($id in (([string]::Join(' ', @($r.Output))) -split '\s+' | Where-Object { $_ -and $_ -ne 'None' })) {
        Write-Host "Deleting snapshot $id"
        aws rds delete-db-snapshot --profile $ProfileName --region $Region --db-snapshot-identifier $id --query DBSnapshot.Status --output text
    }
}

$target = "s3://$($global:Bucket)/$ChainBackupKey"
Write-Host "Deleting $target"
aws s3 rm $target --profile $ProfileName --region $Region
Write-Host 'Done: the next up.ps1 starts a new empty system.'
