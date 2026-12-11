# Calls 5 endpoints of the running system with curl: sign up, login, create wallet, account info, list wallets.
# The API URL is read from the terraform output, so it works after every up.ps1. You type the email and the password
# (the password is not shown, not printed, not saved). Needs the system to be UP. ASCII only (Windows PowerShell 5.1).
. (Join-Path $PSScriptRoot 'common.ps1')
Confirm-AwsLogin

$apiUrl = [string](Get-TfOutputs).api_url.value
if ([string]::IsNullOrWhiteSpace($apiUrl)) { throw 'No api_url: the system is not up (run up.ps1).' }
$base = $apiUrl.TrimEnd('/')

Write-Host "API: $base"
$email = Read-Host 'Email of the test account to create'
$sec = Read-Host 'Password for it (typed here, not shown, not saved)' -AsSecureString
$pw = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))

$body = Join-Path $env:TEMP ('bb-body-' + [guid]::NewGuid().ToString('N') + '.json')
$json = (@{ email = $email; password = $pw } | ConvertTo-Json -Compress)
[IO.File]::WriteAllText($body, $json, (New-Object Text.UTF8Encoding($false)))

# Tokens are shortened on screen; everything else is printed as returned.
function Mask($text) {
    return [regex]::Replace($text, '("(?:accessToken|refreshToken)"\s*:\s*")([^"]{12})[^"]*(")', '$1$2...(shortened)$3')
}

function Call($n, $title, $shown, $curlArgs) {
    Write-Host ''
    Write-Host "== $n/5 $title" -ForegroundColor Cyan
    Write-Host "   $shown" -ForegroundColor DarkGray
    $out = & curl.exe -s -m 60 -w "`n%{http_code}" @curlArgs
    $lines = @($out -split "`n")
    $code = $lines[-1].Trim()
    $resp = ($lines[0..($lines.Count - 2)] -join "`n")
    Write-Host ("   HTTP " + $code)
    Write-Host ("   " + (Mask $resp))
    return @{ code = $code; body = $resp }
}

try {
    $r1 = Call 1 'sign up' "curl -X POST $base/auth/sign-up -H 'Content-Type: application/json' -d '{email, password}'" `
        @('-X', 'POST', "$base/auth/sign-up", '-H', 'Content-Type: application/json', '--data-binary', "@$body")

    $r2 = Call 2 'login' "curl -X POST $base/auth/login -H 'Content-Type: application/json' -d '{email, password}'" `
        @('-X', 'POST', "$base/auth/login", '-H', 'Content-Type: application/json', '--data-binary', "@$body")
    $token = $null
    try { $token = ($r2.body | ConvertFrom-Json).accessToken } catch { }
    if (-not $token) { throw 'No accessToken in the login response: stopping here.' }
    $auth = "Authorization: Bearer $token"

    $r3 = Call 3 'create wallet' "curl -X POST $base/blockbet/wallet -H 'Authorization: Bearer <token>'" `
        @('-X', 'POST', "$base/blockbet/wallet", '-H', $auth)

    $r4 = Call 4 'account info' "curl $base/blockbet/infos -H 'Authorization: Bearer <token>'" `
        @("$base/blockbet/infos", '-H', $auth)

    $r5 = Call 5 'list wallets' "curl $base/blockbet/wallets -H 'Authorization: Bearer <token>'" `
        @("$base/blockbet/wallets", '-H', $auth)

    Write-Host ''
    Write-Host 'Done.' -ForegroundColor Green
}
finally {
    Remove-Item -Force $body -ErrorAction SilentlyContinue
    $pw = $null
}
