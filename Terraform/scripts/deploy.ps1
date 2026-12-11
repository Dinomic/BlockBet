# Puts a new backend image on the machines that are ALREADY running (no down/up needed). Build and push the image first
# with build-push.ps1. The backends are updated ONE AT A TIME, so the other one keeps serving behind the load balancer:
#   1. the new image is pulled from ECR
#   2. the running container is stopped and kept under the name backend-old
#   3. the new container is started with the same env file and flags as the first boot
#   4. it must answer /actuator/health with UP within 5 minutes
#   5. UP: backend-old is removed and the next machine is done. Not UP: the new container is removed, backend-old is started
#      again and the script stops with an error, so the second machine is never touched.
#   .\deploy.ps1                 deploys the tag "latest"
#   .\deploy.ps1 -Tag 20261211-1559   deploys that exact tag (use it to roll back to an older build)
#   .\deploy.ps1 -Yes            no question
# Not done by this script: refreshing the secrets. They are read from SSM only when a machine is created, so a changed
# secret needs a down/up (or a new machine).
param([string]$Tag = 'latest', [switch]$Yes)

. (Join-Path $PSScriptRoot 'common.ps1')
Confirm-AwsLogin

$outputs = Get-TfOutputs
if (-not ($outputs.PSObject.Properties.Name -contains 'backend_instance_ids')) { throw 'The system is not up (run up.ps1).' }

$registry = "$($global:AccountId).dkr.ecr.$Region.amazonaws.com"
$image = "$registry/blockbet-backend:$Tag"
$machines = @($outputs.backend_instance_ids.value.PSObject.Properties | Sort-Object Name)

Write-Host "Image: $image"
foreach ($m in $machines) { Write-Host ("  {0}  {1}" -f $m.Name, $m.Value) }
Confirm-Step 'Replace the backend container on these machines, one at a time?' -Yes:$Yes

$commands = @(
    'set -u',
    "aws ecr get-login-password --region $Region | docker login --username AWS --password-stdin $registry",
    "docker pull $image || exit 1",
    'docker rm -f backend-old >/dev/null 2>&1',
    'docker stop backend',
    'docker rename backend backend-old',
    "docker run -d --name backend --restart unless-stopped -p 8080:8080 --env-file /opt/backend/backend.env $image",
    'ok=0',
    'for i in $(seq 1 60); do',
    '  if curl -fs -m 5 http://localhost:8080/actuator/health | grep -q UP; then ok=1; break; fi',
    '  sleep 5',
    'done',
    'if [ "$ok" = 1 ]; then',
    '  docker rm backend-old',
    '  echo "new container is UP, old one removed"',
    'else',
    '  echo "new container did NOT become UP: going back to the old one"',
    '  docker logs --tail 30 backend 2>&1',
    '  docker rm -f backend',
    '  docker rename backend-old backend',
    '  docker start backend',
    '  exit 1',
    'fi'
)

foreach ($m in $machines) {
    Write-Host ''
    Write-Host "== $($m.Name) ($($m.Value))" -ForegroundColor Cyan
    Invoke-SsmCommand @([string]$m.Value) $commands 600
}

Write-Host ''
Write-Host 'Both backends run the new image.' -ForegroundColor Green
Write-Host 'Look at the load balancer targets if you want to be sure: both must be healthy.'
