# Builds the backend image from Backend/ (inside WSL, with Docker) and pushes it to ECR as two tags: a fixed one
# (yyyyMMdd-HHmm, for rollbacks) and "latest". The machines pick it up on the next up.ps1, or now with deploy.ps1.
# Needs: WSL with Docker, aws CLI, a valid SSO session (it logs in when it has expired).
. (Join-Path $PSScriptRoot 'common.ps1')
Confirm-AwsLogin

$registry = "$($global:AccountId).dkr.ecr.$Region.amazonaws.com"
$repo = "$registry/blockbet-backend"
$tag = Get-Date -Format 'yyyyMMdd-HHmm'
$backendDir = (Resolve-Path (Join-Path $PSScriptRoot '..\..\Backend')).Path
$wslBackendDir = (wsl wslpath -a $backendDir).Trim()

Write-Host '== 1/3 docker login to ECR (the token is piped, not printed)'
aws ecr get-login-password --profile $ProfileName --region $Region | wsl -u root docker login --username AWS --password-stdin $registry
if ($LASTEXITCODE -ne 0) { throw 'docker login failed' }

Write-Host "== 2/3 build the image ($tag) from $backendDir"
wsl -u root docker build -t "${repo}:$tag" -t "${repo}:latest" $wslBackendDir
if ($LASTEXITCODE -ne 0) { throw 'docker build failed' }

Write-Host '== 3/3 push'
wsl -u root docker push "${repo}:$tag"
if ($LASTEXITCODE -ne 0) { throw 'push of the fixed tag failed' }
wsl -u root docker push "${repo}:latest"
if ($LASTEXITCODE -ne 0) { throw 'push of latest failed' }

Write-Host "Done. Pushed tags: $tag and latest"
