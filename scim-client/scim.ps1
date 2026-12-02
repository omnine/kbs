<#
.SYNOPSIS
    Minimal SCIM 2.0 (RFC 7643 / RFC 7644) client for Windows PowerShell 5.1 and PowerShell 7+.

.DESCRIPTION
    Authenticates with a bearer token. Base URL and token come from -Url/-Token or from the
    SCIM_URL / SCIM_TOKEN environment variables (preferred: keeps the token out of history).

    Commands:
      config | schemas | resourcetypes

      users list    [-Filter F] [-Count N] [-StartIndex N] [-Attributes A]
      users get     <id>
      users find    <userName>
      users create  <userName> [-GivenName G] [-FamilyName F] [-DisplayName D] [-Email E] [-Password P]
      users create  -JsonFile <file>
      users replace <id> -JsonFile <file>
      users patch   <id> -JsonFile <file>
      users enable  <id>
      users disable <id>
      users delete  <id>

      groups list    [-Filter F] [-Count N] [-StartIndex N] [-Attributes A]
      groups get     <id>
      groups find    <displayName>
      groups create  <displayName> [<memberUserId>...]
      groups create  -JsonFile <file>
      groups rename  <id> <newDisplayName>
      groups add-member    <groupId> <userId> [<userId>...]
      groups remove-member <groupId> <userId> [<userId>...]
      groups replace <id> -JsonFile <file>
      groups patch   <id> -JsonFile <file>
      groups delete  <id>

      raw <METHOD> <path> [-JsonFile <file>] [-Filter F] [-Count N] [-StartIndex N] [-Attributes A]

    The response body is written as pretty JSON (or as objects with -AsObject); "HTTP <status>"
    goes to the host. Exit code: 0 on 2xx, 1 on an HTTP error, 2 on a usage or connection error.

.EXAMPLE
    $env:SCIM_URL = 'https://idp.example.com/scim/v2'
    $env:SCIM_TOKEN = '<token>'
    .\scim.ps1 users find alice@example.com

.EXAMPLE
    .\scim.ps1 users list -Filter 'emails.value co "@example.com"' -Count 50 -AsObject |
        Select-Object -ExpandProperty Resources | Select-Object id, userName, active

.EXAMPLE
    .\scim.ps1 groups add-member 7f3c... 2819c223... 9a1b...
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)] [string] $Resource,
    [Parameter(Position = 1)] [string] $Action,
    [Parameter(Position = 2, ValueFromRemainingArguments = $true)] [string[]] $Rest = @(),

    [string] $Filter,
    [int]    $Count,
    [int]    $StartIndex,
    [string] $Attributes,
    [string] $JsonFile,
    [string] $GivenName,
    [string] $FamilyName,
    [string] $DisplayName,
    [string] $Email,
    [string] $Password,

    [string] $Url   = $env:SCIM_URL,
    [string] $Token = $env:SCIM_TOKEN,
    [switch] $Insecure = ($env:SCIM_INSECURE -eq '1'),
    [switch] $AsObject
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

$ScimType    = 'application/scim+json'
$SchemaUser  = 'urn:ietf:params:scim:schemas:core:2.0:User'
$SchemaGroup = 'urn:ietf:params:scim:schemas:core:2.0:Group'
$SchemaPatch = 'urn:ietf:params:scim:api:messages:2.0:PatchOp'

function Stop-Usage([string] $Message) {
    [Console]::Error.WriteLine("scim: $Message")
    exit 2
}

if (-not $Resource -or $Resource -in 'help', '-h', '--help', '-?') {
    Get-Help $PSCommandPath -Detailed
    exit 0
}
# config/schemas/resourcetypes take no action; anything in that slot is just a positional argument.
if ($Resource -notin 'users', 'groups', 'raw' -and $Action) { $Rest = @($Action) + $Rest; $Action = '' }

if (-not $Url)   { Stop-Usage 'SCIM base URL missing: set $env:SCIM_URL or pass -Url' }
if (-not $Token) { Stop-Usage 'Bearer token missing: set $env:SCIM_TOKEN or pass -Token' }

# Windows PowerShell 5.1 (.NET Framework) may not offer TLS 1.2 by default, and has no -SkipCertificateCheck.
if ($PSVersionTable.PSVersion.Major -lt 6) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if ($Insecure) {
        # A PowerShell script block can't be the callback: .NET calls it on a thread with no runspace.
        if (-not ('ScimTrustAll' -as [type])) {
            Add-Type -TypeDefinition @'
public static class ScimTrustAll {
    public static void Enable() {
        System.Net.ServicePointManager.ServerCertificateValidationCallback = delegate { return true; };
    }
}
'@
        }
        [ScimTrustAll]::Enable()
    }
}

function Invoke-Scim {
    param([string] $Method, [string] $Path, $Body, [hashtable] $Query = @{})

    $uri = $Url.TrimEnd('/') + '/' + $Path.TrimStart('/')
    if ($Query.Count) {
        $uri += '?' + (($Query.GetEnumerator() | ForEach-Object {
            '{0}={1}' -f $_.Key, [Uri]::EscapeDataString([string] $_.Value) }) -join '&')
    }

    $req = @{
        Method          = $Method
        Uri             = $uri
        Headers         = @{ Authorization = "Bearer $Token"; Accept = $ScimType }
        UseBasicParsing = $true
    }
    if ($null -ne $Body) {
        if ($Body -isnot [string]) { $Body = ConvertTo-Json -InputObject $Body -Depth 20 -Compress }
        $req.Body        = [Text.Encoding]::UTF8.GetBytes($Body)   # explicit UTF-8, also on 5.1
        $req.ContentType = $ScimType
    }
    if ($Insecure -and $PSVersionTable.PSVersion.Major -ge 6) { $req.SkipCertificateCheck = $true }

    try {
        $resp    = Invoke-WebRequest @req
        $status  = [int] $resp.StatusCode
        $content = $resp.Content
    } catch {
        # No HTTP response at all (TLS/certificate, DNS, connection refused): the exception has no
        # Response property, so look it up without tripping Set-StrictMode.
        $r = if ($_.Exception.PSObject.Properties['Response']) { $_.Exception.Response } else { $null }
        if ($null -eq $r) {
            $msgs = @(); $e = $_.Exception
            while ($e) { $msgs += $e.Message; $e = $e.InnerException }
            $msg = ($msgs | Select-Object -Unique) -join ' -> '
            if ($msg -match 'SSL|TLS|certificate|trust relationship') {
                $msg += "`n      Self-signed or IP-address certificate? Test with -Insecure (or `$env:SCIM_INSECURE = '1')."
            }
            Stop-Usage "$Method $uri failed: $msg"
        }
        $status  = [int] $r.StatusCode
        $content = if ($_.ErrorDetails) { $_.ErrorDetails.Message } else { '' }
    }
    if ($content -is [byte[]]) { $content = [Text.Encoding]::UTF8.GetString($content) }

    if ($content) {
        try   { $obj = $content | ConvertFrom-Json } catch { $obj = $null }
        if     ($null -eq $obj) { Write-Output $content }
        elseif ($AsObject)      { Write-Output $obj }
        else                    { Write-Output (ConvertTo-Json -InputObject $obj -Depth 20) }
    }
    Write-Host "HTTP $status" -ForegroundColor $(if ($status -lt 300) { 'Green' } else { 'Red' })
    if ($status -ge 300) { exit 1 }
}

function Assert-Args([int] $N, [string] $UsageText) {
    if ($Rest.Count -lt $N) { Stop-Usage "usage: scim.ps1 $UsageText" }
}

function Get-JsonBody([string] $What) {
    if (-not $JsonFile) { Stop-Usage "$What needs -JsonFile <file>" }
    if (-not (Test-Path -LiteralPath $JsonFile)) { Stop-Usage "cannot read $JsonFile" }
    Get-Content -LiteralPath $JsonFile -Raw -Encoding UTF8
}

function Get-ListQuery {
    $q = @{}
    if ($Filter)     { $q.filter     = $Filter }
    if ($Count)      { $q.count      = $Count }
    if ($StartIndex) { $q.startIndex = $StartIndex }
    if ($Attributes) { $q.attributes = $Attributes }
    $q
}

function New-PatchDoc([object[]] $Operations) {
    [ordered]@{ schemas = @($SchemaPatch); Operations = @($Operations) }
}

function ConvertTo-MemberList([string[]] $UserIds) {
    , @($UserIds | ForEach-Object { @{ value = $_ } })
}

# SCIM string literal for filters/paths: "..." with backslash and quote escaped.
function ConvertTo-ScimString([string] $s) { '"' + ($s -replace '\\', '\\' -replace '"', '\"') + '"' }

switch ("$($Resource.ToLower()):$($Action.ToLower())") {
    'config:'        { Invoke-Scim GET ServiceProviderConfig }
    'schemas:'       { Invoke-Scim GET Schemas }
    'resourcetypes:' { Invoke-Scim GET ResourceTypes }

    'users:list' { Invoke-Scim GET Users -Query (Get-ListQuery) }
    'users:get'  { Assert-Args 1 'users get <id>'; Invoke-Scim GET "Users/$($Rest[0])" }
    'users:find' {
        Assert-Args 1 'users find <userName>'
        $Filter = "userName eq $(ConvertTo-ScimString $Rest[0])"
        Invoke-Scim GET Users -Query (Get-ListQuery)
    }
    'users:create' {
        if ($JsonFile) { Invoke-Scim POST Users (Get-JsonBody 'users create'); break }
        Assert-Args 1 'users create <userName> [-GivenName G] [-FamilyName F] [-DisplayName D] [-Email E] [-Password P]'
        $u = [ordered]@{ schemas = @($SchemaUser); userName = $Rest[0]; active = $true }
        if ($GivenName -or $FamilyName) {
            $u.name = [ordered]@{}
            if ($GivenName)  { $u.name.givenName  = $GivenName }
            if ($FamilyName) { $u.name.familyName = $FamilyName }
        }
        if ($DisplayName) { $u.displayName = $DisplayName }
        if ($Email)       { $u.emails = @(@{ value = $Email; type = 'work'; primary = $true }) }
        if ($Password)    { $u.password = $Password }
        Invoke-Scim POST Users $u
    }
    'users:replace' { Assert-Args 1 'users replace <id> -JsonFile <file>'; Invoke-Scim PUT   "Users/$($Rest[0])" (Get-JsonBody 'users replace') }
    'users:patch'   { Assert-Args 1 'users patch <id> -JsonFile <file>';   Invoke-Scim PATCH "Users/$($Rest[0])" (Get-JsonBody 'users patch') }
    'users:enable'  {
        Assert-Args 1 'users enable <id>'
        Invoke-Scim PATCH "Users/$($Rest[0])" (New-PatchDoc @{ op = 'replace'; path = 'active'; value = $true })
    }
    'users:disable' {
        Assert-Args 1 'users disable <id>'
        Invoke-Scim PATCH "Users/$($Rest[0])" (New-PatchDoc @{ op = 'replace'; path = 'active'; value = $false })
    }
    'users:delete'  { Assert-Args 1 'users delete <id>'; Invoke-Scim DELETE "Users/$($Rest[0])" }

    'groups:list' { Invoke-Scim GET Groups -Query (Get-ListQuery) }
    'groups:get'  { Assert-Args 1 'groups get <id>'; Invoke-Scim GET "Groups/$($Rest[0])" }
    'groups:find' {
        Assert-Args 1 'groups find <displayName>'
        $Filter = "displayName eq $(ConvertTo-ScimString $Rest[0])"
        Invoke-Scim GET Groups -Query (Get-ListQuery)
    }
    'groups:create' {
        if ($JsonFile) { Invoke-Scim POST Groups (Get-JsonBody 'groups create'); break }
        Assert-Args 1 'groups create <displayName> [<memberUserId>...]'
        $g = [ordered]@{ schemas = @($SchemaGroup); displayName = $Rest[0] }
        if ($Rest.Count -gt 1) { $g.members = ConvertTo-MemberList $Rest[1..($Rest.Count - 1)] }
        Invoke-Scim POST Groups $g
    }
    'groups:rename' {
        Assert-Args 2 'groups rename <id> <newDisplayName>'
        Invoke-Scim PATCH "Groups/$($Rest[0])" (New-PatchDoc @{ op = 'replace'; path = 'displayName'; value = $Rest[1] })
    }
    'groups:add-member' {
        Assert-Args 2 'groups add-member <groupId> <userId> [<userId>...]'
        $members = ConvertTo-MemberList $Rest[1..($Rest.Count - 1)]
        Invoke-Scim PATCH "Groups/$($Rest[0])" (New-PatchDoc @{ op = 'add'; path = 'members'; value = $members })
    }
    'groups:remove-member' {
        Assert-Args 2 'groups remove-member <groupId> <userId> [<userId>...]'
        $ops = @($Rest[1..($Rest.Count - 1)] | ForEach-Object {
            @{ op = 'remove'; path = "members[value eq $(ConvertTo-ScimString $_)]" } })
        Invoke-Scim PATCH "Groups/$($Rest[0])" (New-PatchDoc $ops)
    }
    'groups:replace' { Assert-Args 1 'groups replace <id> -JsonFile <file>'; Invoke-Scim PUT   "Groups/$($Rest[0])" (Get-JsonBody 'groups replace') }
    'groups:patch'   { Assert-Args 1 'groups patch <id> -JsonFile <file>';   Invoke-Scim PATCH "Groups/$($Rest[0])" (Get-JsonBody 'groups patch') }
    'groups:delete'  { Assert-Args 1 'groups delete <id>'; Invoke-Scim DELETE "Groups/$($Rest[0])" }

    { $_ -like 'raw:*' } {
        Assert-Args 1 'raw <METHOD> <path> [-JsonFile <file>]'
        $body = if ($JsonFile) { Get-JsonBody 'raw' } else { $null }
        Invoke-Scim $Action.ToUpper() $Rest[0] $body -Query (Get-ListQuery)
    }

    default { Stop-Usage "unknown command '$Resource $Action' (see: Get-Help .\scim.ps1 -Detailed)" }
}

exit 0
