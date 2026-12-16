<#
.SYNOPSIS
  Logs in through the SSO OIDC authorization code flow and prints the token and userinfo responses.

.DESCRIPTION
  Register the redirect URI (default http://localhost:8765/cb) on the OIDC client first.
  The output contains live tokens: do not paste it into tickets or chats.

.EXAMPLE
  .\oidc-check.ps1 -BaseUrl https://sso.example.com:8074 -ClientId my-client-id
#>
#Requires -Version 7.5
param(
    [Parameter(Mandatory)] [string] $BaseUrl,
    [Parameter(Mandatory)] [string] $ClientId,
    [securestring] $ClientSecret,
    [string] $Scope = 'openid profile email',
    [int] $Port = 8765,
    [int] $TimeoutSeconds = 180,
    [switch] $Refresh,     # also exercise the refresh_token grant
    [switch] $NoBrowser    # print the login URL only, e.g. to use a private window
)
$ErrorActionPreference = 'Stop'

function Show-Section($title, $body) {
    Write-Host "`n=== $title ===" -ForegroundColor Cyan
    Write-Output $body
}

function ConvertFrom-Jwt($jwt) {
    foreach ($part in $jwt.Split('.')[0..1]) {
        $p = $part.Replace('-', '+').Replace('_', '/')
        $p = $p.PadRight($p.Length + (4 - $p.Length % 4) % 4, '=')
        [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p)) | ConvertFrom-Json -DateKind String | ConvertTo-Json -Depth 20
    }
}

# Prints the status and body even for error responses, then returns the body.
function Invoke-Endpoint($title, $request) {
    $r = Invoke-WebRequest @request -SkipCertificateCheck -SkipHttpErrorCheck
    $body = $r.Content -is [byte[]] ? [Text.Encoding]::UTF8.GetString($r.Content) : $r.Content
    $pretty = try { $body | ConvertFrom-Json -DateKind String | ConvertTo-Json -Depth 20 } catch { $body }
    Show-Section "$title - HTTP $($r.StatusCode) $($r.Headers['Content-Type'])" $pretty | Out-Host
    if ($r.StatusCode -ne 200) { throw "$title failed with HTTP $($r.StatusCode)" }
    $body
}

if (-not $ClientSecret) { $ClientSecret = Read-Host 'Client secret' -AsSecureString }
$secret = ConvertFrom-SecureString $ClientSecret -AsPlainText

$connect = "$($BaseUrl.TrimEnd('/'))/sso/v1/authc/oauth/connect"
$redirectUri = "http://localhost:$Port/cb"
$state = [guid]::NewGuid().ToString('N')
$nonce = [guid]::NewGuid().ToString('N')
$query = [ordered]@{
    client_id = $ClientId; redirect_uri = $redirectUri; scope = $Scope
    response_type = 'code'; response_mode = 'query'; state = $state; nonce = $nonce
}
$loginUrl = "$connect/authorize?" + (($query.GetEnumerator() | ForEach-Object {
    "$($_.Key)=$([uri]::EscapeDataString($_.Value))" }) -join '&')

# Wait for the browser to come back with the code
$listener = [Net.HttpListener]::new()
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()
try {
    Write-Host "Log in at:`n$loginUrl"
    if (-not $NoBrowser) { Start-Process $loginUrl }
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $pending = $listener.GetContextAsync()
        while (-not $pending.Wait(250)) {
            if ((Get-Date) -gt $deadline) { throw "No redirect to $redirectUri within $TimeoutSeconds seconds" }
        }
        $context = $pending.Result
        $reply = $context.Request.QueryString
        $isCallback = $context.Request.Url.AbsolutePath -eq '/cb'
        $context.Response.StatusCode = $isCallback ? 200 : 404
        $context.Response.ContentType = 'text/plain'
        $context.Response.Close([Text.Encoding]::UTF8.GetBytes('Done. Return to the terminal.'), $true)
    } until ($isCallback)
} finally {
    $listener.Close()
}
if ($reply['error']) { throw "Login failed: $($reply['error']) $($reply['error_description'])" }
if ($reply['state'] -ne $state) { throw 'The state in the redirect does not match the request' }
if (-not $reply['code']) { throw 'The redirect has no code' }

$client = @{ client_id = $ClientId; client_secret = $secret }
$tokens = Invoke-Endpoint 'TOKEN' @{
    Uri = "$connect/token"; Method = 'Post'
    Body = $client + @{ grant_type = 'authorization_code'; code = $reply['code']; redirect_uri = $redirectUri }
} | ConvertFrom-Json

Show-Section 'ID TOKEN (header, claims; signature not verified)' (ConvertFrom-Jwt $tokens.id_token)
Show-Section 'ACCESS TOKEN (header, claims; signature not verified)' (ConvertFrom-Jwt $tokens.access_token)

$userinfo = Invoke-Endpoint 'USERINFO' @{
    Uri = "$connect/userinfo"; Headers = @{ Authorization = "Bearer $($tokens.access_token)" }
}
if ($userinfo -match '^[\w-]+\.[\w-]+\.[\w-]*$') {
    Show-Section 'USERINFO JWT (header, claims; signature not verified)' (ConvertFrom-Jwt $userinfo)
}

if ($Refresh) {
    $null = Invoke-Endpoint 'REFRESH' @{
        Uri = "$connect/token"; Method = 'Post'
        Body = $client + @{ grant_type = 'refresh_token'; refresh_token = $tokens.refresh_token }
    }
}
