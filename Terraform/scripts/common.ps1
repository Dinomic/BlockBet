# Shared helpers for up.ps1, down.ps1 and reset-data.ps1 (dot-sourced, not run on its own).
# Windows PowerShell 5.1 compatible. ASCII only on purpose: 5.1 reads a file without a BOM as ANSI.

$ErrorActionPreference = 'Stop'

# Without this the AWS CLI shows long output in a pager ("-- More --") and waits for a key press.
$env:AWS_PAGER = ''

$ProfileName = 'blockbet'
$Region = 'ap-southeast-1'
$TerraformDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'envs\prod'
$DbIdentifier = 'blockbet-prod'
$ChainBackupKey = 'chain/backup/chain-data.tar.gz'

# Runs a command that is allowed to fail: returns @{ Code; Output } instead of throwing. Windows PowerShell 5.1 turns
# the stderr of a native command into an error record when ErrorActionPreference is Stop, so it is relaxed here.
function Invoke-Quiet {
    param([scriptblock]$Command)
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $Command 2>$null
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previous
    }
    return @{ Code = $code; Output = $output }
}

# Makes sure the SSO session is valid (logs in when it is not) and sets $AccountId and $Bucket.
function Confirm-AwsLogin {
    $r = Invoke-Quiet { aws sts get-caller-identity --profile $ProfileName --query Account --output text }
    if ($r.Code -ne 0) {
        Write-Host 'The AWS session has expired: logging in (a browser page opens).'
        aws sso login --profile $ProfileName
        if ($LASTEXITCODE -ne 0) { throw 'aws sso login failed' }
        $r = Invoke-Quiet { aws sts get-caller-identity --profile $ProfileName --query Account --output text }
        if ($r.Code -ne 0) { throw 'Still no valid AWS session after login' }
    }
    $global:AccountId = ([string]$r.Output).Trim()
    $global:Bucket = "blockbet-artifacts-$($global:AccountId)"
}

function Invoke-Terraform {
    param([string[]]$TfArgs)
    & terraform "-chdir=$TerraformDir" @TfArgs
    if ($LASTEXITCODE -ne 0) { throw "terraform failed (exit code $LASTEXITCODE)" }
}

function Get-TfOutputs {
    $r = Invoke-Quiet { terraform "-chdir=$TerraformDir" output -json }
    if ($r.Code -ne 0) { throw 'Could not read the terraform outputs (is terraform init done in envs\prod?)' }
    $text = [string]::Join("`n", @($r.Output))
    if ([string]::IsNullOrWhiteSpace($text)) { return (ConvertFrom-Json '{}') }
    return (ConvertFrom-Json $text)
}

function Confirm-Step {
    param([string]$Question, [switch]$Yes)
    if ($Yes) { return }
    $answer = Read-Host "$Question (y/N)"
    if ($answer -notmatch '^(y|yes)$') { throw 'Cancelled, nothing more was done.' }
}

# Newest manual RDS snapshot of the database that is available, or $null.
function Get-LatestSnapshot {
    $query = "sort_by(DBSnapshots[?DBInstanceIdentifier=='$DbIdentifier' && Status=='available'],&SnapshotCreateTime)[-1].DBSnapshotIdentifier"
    $r = Invoke-Quiet { aws rds describe-db-snapshots --profile $ProfileName --region $Region --snapshot-type manual --query $query --output text }
    if ($r.Code -ne 0) { return $null }
    $id = ([string]$r.Output).Trim()
    if ($id -eq '' -or $id -eq 'None') { return $null }
    return $id
}

function Test-ChainBackup {
    $r = Invoke-Quiet { aws s3 ls "s3://$($global:Bucket)/$ChainBackupKey" --profile $ProfileName --region $Region }
    return ($r.Code -eq 0)
}

# Runs shell commands on EC2 instances through SSM (no SSH) and waits for each one. Throws if any instance fails.
function Invoke-SsmCommand {
    param([string[]]$InstanceIds, [string[]]$Commands, [int]$TimeoutSeconds = 1200)

    $file = Join-Path $env:TEMP ('bb-ssm-' + [guid]::NewGuid().ToString('N') + '.json')
    try {
        $json = ConvertTo-Json -InputObject @{ commands = [string[]]$Commands } -Compress
        [IO.File]::WriteAllText($file, $json, (New-Object Text.UTF8Encoding($false)))
        $commandId = (aws ssm send-command --profile $ProfileName --region $Region --instance-ids $InstanceIds --document-name AWS-RunShellScript --parameters "file://$file" --query Command.CommandId --output text)
        if ($LASTEXITCODE -ne 0) { throw 'aws ssm send-command failed' }
        $commandId = ([string]$commandId).Trim()
    }
    finally {
        Remove-Item -Force $file -ErrorAction SilentlyContinue
    }

    foreach ($instance in $InstanceIds) {
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        $status = 'Pending'
        while ($true) {
            Start-Sleep -Seconds 5
            $r = Invoke-Quiet { aws ssm get-command-invocation --profile $ProfileName --region $Region --command-id $commandId --instance-id $instance --query Status --output text }
            # Right after sending, the invocation may not exist yet: treat that as still pending.
            if ($r.Code -eq 0) { $status = ([string]$r.Output).Trim() }
            if ($status -notin @('Pending', 'InProgress', 'Delayed')) { break }
            if ((Get-Date) -gt $deadline) { throw "Timed out waiting for $instance" }
        }
        if ($status -ne 'Success') {
            $err = Invoke-Quiet { aws ssm get-command-invocation --profile $ProfileName --region $Region --command-id $commandId --instance-id $instance --query StandardErrorContent --output text }
            Write-Host ([string]::Join("`n", @($err.Output)))
            throw "The command failed on $instance (status $status)"
        }
        Write-Host "   $instance : done"
    }
}
