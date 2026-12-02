# scim-client

How to talk to a **SCIM 2.0** service provider ([RFC 7643](https://datatracker.ietf.org/doc/html/rfc7643)
schema, [RFC 7644](https://datatracker.ietf.org/doc/html/rfc7644) protocol) from the command line, using
**bearer token** authentication. It covers listing, getting, finding, creating, updating, disabling and
deleting **users** and **groups**, and managing group membership.

There are two ways to do it:

1. **Helper scripts.** Short commands like `scim users find alice`.
   - `scim.sh` for Linux, macOS and Git Bash (needs bash 4+ and curl 7.55+)
   - `scim.ps1` for Windows (Windows PowerShell 5.1 or PowerShell 7+; PowerShell 7 also runs it on Linux)
2. **Raw requests.** `curl` / `Invoke-RestMethod` one-liners you can copy into your own scripts.
   [See below](#raw-requests-linux--curl).

| File | Purpose |
|---|---|
| `scim.sh` | Bash client (curl). Pretty-prints with `jq` or `python3` when one is installed |
| `scim.ps1` | PowerShell client (`Invoke-WebRequest`), no modules needed |

## 1. Settings

Both scripts read two environment variables:

| Variable | Example | Notes |
|---|---|---|
| `SCIM_URL` | `https://idp.example.com/scim/v2` | Base URL: the part before `/Users` and `/Groups` |
| `SCIM_TOKEN` | `eyJhbGciOi...` | Bearer token. Sent as `Authorization: Bearer <token>` |
| `SCIM_INSECURE` | `1` | Optional. Skips TLS certificate checks. **Use only against test servers** |

Put the token in an environment variable, not on the command line, so it doesn't end up in your shell history.

**Linux / macOS**

```bash
export SCIM_URL='https://idp.example.com/scim/v2'
read -rsp 'SCIM token: ' SCIM_TOKEN && echo && export SCIM_TOKEN
```

**Windows (PowerShell)**

```powershell
$env:SCIM_URL = 'https://idp.example.com/scim/v2'
# PowerShell 7+
$env:SCIM_TOKEN = Read-Host 'SCIM token' -AsSecureString | ConvertFrom-SecureString -AsPlainText
# Windows PowerShell 5.1
$s = Read-Host 'SCIM token' -AsSecureString
$env:SCIM_TOKEN = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))
```

If Windows blocks the script ("running scripts is disabled"), allow it for the current session only:
`Set-ExecutionPolicy -Scope Process Bypass`. If you downloaded it, you can also run `Unblock-File .\scim.ps1`.

`scim.ps1` also accepts `-Url` and `-Token` parameters, which override the environment variables.

## 2. Helper script commands

The two scripts have the same commands. Options are written `--filter` in bash and `-Filter` in PowerShell.

| Task | Linux (`./scim.sh`) | Windows (`.\scim.ps1`) |
|---|---|---|
| Server capabilities | `./scim.sh config` | `.\scim.ps1 config` |
| Supported schemas / resource types | `./scim.sh schemas` / `./scim.sh resourcetypes` | `.\scim.ps1 schemas` / `.\scim.ps1 resourcetypes` |
| **List users** | `./scim.sh users list --count 50 --start 1` | `.\scim.ps1 users list -Count 50 -StartIndex 1` |
| List users with a filter | `./scim.sh users list --filter 'active eq false'` | `.\scim.ps1 users list -Filter 'active eq false'` |
| Return only some attributes | `./scim.sh users list --attributes userName,active` | `.\scim.ps1 users list -Attributes userName,active` |
| **Get user by id** | `./scim.sh users get <id>` | `.\scim.ps1 users get <id>` |
| **Find user by userName** | `./scim.sh users find alice@example.com` | `.\scim.ps1 users find alice@example.com` |
| Create user | `./scim.sh users create alice@example.com --given Alice --family Smith --email alice@example.com` | `.\scim.ps1 users create alice@example.com -GivenName Alice -FamilyName Smith -Email alice@example.com` |
| Create user from a JSON file | `./scim.sh users create --json user.json` | `.\scim.ps1 users create -JsonFile user.json` |
| Replace user (PUT) | `./scim.sh users replace <id> --json user.json` | `.\scim.ps1 users replace <id> -JsonFile user.json` |
| Patch user | `./scim.sh users patch <id> --json patch.json` | `.\scim.ps1 users patch <id> -JsonFile patch.json` |
| Disable / enable user | `./scim.sh users disable <id>` / `users enable <id>` | `.\scim.ps1 users disable <id>` / `users enable <id>` |
| **Delete user** | `./scim.sh users delete <id>` | `.\scim.ps1 users delete <id>` |
| **List groups** | `./scim.sh groups list` | `.\scim.ps1 groups list` |
| **Get group by id** | `./scim.sh groups get <id>` | `.\scim.ps1 groups get <id>` |
| Get group without its member list | `./scim.sh raw GET 'Groups/<id>?excludedAttributes=members'` | `.\scim.ps1 raw GET 'Groups/<id>?excludedAttributes=members'` |
| **Find group by name** | `./scim.sh groups find 'VPN Users'` | `.\scim.ps1 groups find 'VPN Users'` |
| Create group (with optional members) | `./scim.sh groups create 'VPN Users' <userId> <userId>` | `.\scim.ps1 groups create 'VPN Users' <userId> <userId>` |
| Rename group | `./scim.sh groups rename <id> 'Remote Users'` | `.\scim.ps1 groups rename <id> 'Remote Users'` |
| **Add members** | `./scim.sh groups add-member <groupId> <userId> [<userId>...]` | `.\scim.ps1 groups add-member <groupId> <userId> [<userId>...]` |
| **Remove members** | `./scim.sh groups remove-member <groupId> <userId> [<userId>...]` | `.\scim.ps1 groups remove-member <groupId> <userId> [<userId>...]` |
| **Delete group** | `./scim.sh groups delete <id>` | `.\scim.ps1 groups delete <id>` |
| Any other request | `./scim.sh raw POST Bulk --json bulk.json` | `.\scim.ps1 raw POST Bulk -JsonFile bulk.json` |

Full help: `./scim.sh --help` and `Get-Help .\scim.ps1 -Detailed`.

**Output and exit codes.** The response body goes to stdout (pretty-printed JSON) and `HTTP <status>`
goes to stderr / the host, so you can pipe the body. The exit code is **0** on a 2xx response,
**1** on an HTTP error (the SCIM error body is still printed), and **2** on a usage or connection error.

**Working with results**

```bash
# Linux: id of a user by userName (needs jq)
uid=$(./scim.sh users find alice@example.com 2>/dev/null | jq -r '.Resources[0].id')
./scim.sh users disable "$uid"
```

```powershell
# Windows: -AsObject returns PowerShell objects instead of JSON text
$uid = (.\scim.ps1 users find alice@example.com -AsObject).Resources[0].id
.\scim.ps1 users disable $uid

.\scim.ps1 users list -Count 200 -AsObject |
    Select-Object -ExpandProperty Resources |
    Select-Object id, userName, active | Format-Table
```

> `delete` really deletes and there is no confirmation prompt. Many identity providers keep a
> record of deprovisioned users, so consider `users disable` first.

## 3. Raw requests: Linux / curl

Use these headers on every request:

- `Authorization: Bearer $SCIM_TOKEN`
- `Accept: application/scim+json`
- `Content-Type: application/scim+json` on requests that have a body (POST, PUT, PATCH)

```bash
H=(-H "Authorization: Bearer $SCIM_TOKEN" -H 'Accept: application/scim+json')
J=(-H 'Content-Type: application/scim+json')
B=${SCIM_URL%/}
```

> The token is part of the curl command line here, so other local users can see it in `ps` while the
> command runs. `scim.sh` avoids this by passing the header on stdin (`-H @-`).

### Discovery

```bash
curl -sS "${H[@]}" "$B/ServiceProviderConfig"   # patch/bulk/filter/sort support, max results
curl -sS "${H[@]}" "$B/ResourceTypes"
curl -sS "${H[@]}" "$B/Schemas"
```

### Users

```bash
# List (paged)
curl -sS "${H[@]}" "$B/Users?startIndex=1&count=100"

# Filter. -G with --data-urlencode encodes spaces and quotes for you
curl -sS "${H[@]}" -G --data-urlencode 'filter=userName eq "alice@example.com"' "$B/Users"
curl -sS "${H[@]}" -G --data-urlencode 'filter=emails.value co "@example.com" and active eq true' \
     --data-urlencode 'attributes=id,userName' "$B/Users"

# Get by id
curl -sS "${H[@]}" "$B/Users/2819c223-7f76-453a-919d-413861904646"

# Create
curl -sS "${H[@]}" "${J[@]}" -X POST "$B/Users" --data-binary @- <<'EOF'
{
  "schemas": ["urn:ietf:params:scim:schemas:core:2.0:User"],
  "userName": "alice@example.com",
  "name": { "givenName": "Alice", "familyName": "Smith" },
  "emails": [{ "value": "alice@example.com", "type": "work", "primary": true }],
  "active": true
}
EOF

# Replace (PUT). Send the whole resource; attributes you leave out are cleared
curl -sS "${H[@]}" "${J[@]}" -X PUT "$B/Users/<id>" --data-binary @user.json

# Disable (PATCH)
curl -sS "${H[@]}" "${J[@]}" -X PATCH "$B/Users/<id>" --data-binary '{
  "schemas": ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
  "Operations": [{ "op": "replace", "path": "active", "value": false }]
}'

# Delete. Expect HTTP 204 with an empty body
curl -sS "${H[@]}" -X DELETE -o /dev/null -w '%{http_code}\n' "$B/Users/<id>"
```

### Groups

```bash
# List, without the (possibly huge) member lists
curl -sS "${H[@]}" "$B/Groups?excludedAttributes=members"

# Find by name
curl -sS "${H[@]}" -G --data-urlencode 'filter=displayName eq "VPN Users"' "$B/Groups"

# Get by id
curl -sS "${H[@]}" "$B/Groups/<groupId>"

# Groups a user belongs to (if the server supports filtering on members)
curl -sS "${H[@]}" -G --data-urlencode 'filter=members.value eq "<userId>"' \
     --data-urlencode 'attributes=displayName' "$B/Groups"

# Create
curl -sS "${H[@]}" "${J[@]}" -X POST "$B/Groups" --data-binary '{
  "schemas": ["urn:ietf:params:scim:schemas:core:2.0:Group"],
  "displayName": "VPN Users",
  "members": [{ "value": "<userId>" }]
}'

# Add members
curl -sS "${H[@]}" "${J[@]}" -X PATCH "$B/Groups/<groupId>" --data-binary '{
  "schemas": ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
  "Operations": [{ "op": "add", "path": "members", "value": [{ "value": "<userId1>" }, { "value": "<userId2>" }] }]
}'

# Remove a member
curl -sS "${H[@]}" "${J[@]}" -X PATCH "$B/Groups/<groupId>" --data-binary '{
  "schemas": ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
  "Operations": [{ "op": "remove", "path": "members[value eq \"<userId>\"]" }]
}'

# Rename
curl -sS "${H[@]}" "${J[@]}" -X PATCH "$B/Groups/<groupId>" --data-binary '{
  "schemas": ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
  "Operations": [{ "op": "replace", "path": "displayName", "value": "Remote Users" }]
}'

# Delete
curl -sS "${H[@]}" -X DELETE -o /dev/null -w '%{http_code}\n' "$B/Groups/<groupId>"
```

## 4. Raw requests: Windows / PowerShell

`Invoke-RestMethod` works in Windows PowerShell 5.1 and PowerShell 7.

```powershell
$B = $env:SCIM_URL.TrimEnd('/')
$H = @{ Authorization = "Bearer $env:SCIM_TOKEN"; Accept = 'application/scim+json' }
$CT = 'application/scim+json'
# Windows PowerShell 5.1 only: make sure TLS 1.2 is enabled
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 'Tls12'

function Send-Scim($Method, $Path, $Body) {          # small helper: JSON body, UTF-8
    $p = @{ Method = $Method; Uri = "$B/$Path"; Headers = $H; ContentType = $CT }
    if ($Body) { $p.Body = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Depth 10 -Compress)) }
    Invoke-RestMethod @p
}
$PatchOp = 'urn:ietf:params:scim:api:messages:2.0:PatchOp'
```

### Discovery

```powershell
Invoke-RestMethod -Uri "$B/ServiceProviderConfig" -Headers $H
Invoke-RestMethod -Uri "$B/ResourceTypes" -Headers $H
Invoke-RestMethod -Uri "$B/Schemas" -Headers $H
```

### Users

```powershell
# List (paged)
Invoke-RestMethod -Uri "$B/Users?startIndex=1&count=100" -Headers $H

# Filter. Escape the value with [Uri]::EscapeDataString
$f = [Uri]::EscapeDataString('userName eq "alice@example.com"')
$r = Invoke-RestMethod -Uri "$B/Users?filter=$f" -Headers $H
$uid = $r.Resources[0].id

# Get by id
Invoke-RestMethod -Uri "$B/Users/$uid" -Headers $H

# Create
Send-Scim POST Users ([ordered]@{
    schemas  = @('urn:ietf:params:scim:schemas:core:2.0:User')
    userName = 'alice@example.com'
    name     = @{ givenName = 'Alice'; familyName = 'Smith' }
    emails   = @(@{ value = 'alice@example.com'; type = 'work'; primary = $true })
    active   = $true
})

# Disable
Send-Scim PATCH "Users/$uid" @{ schemas = @($PatchOp); Operations = @(@{ op = 'replace'; path = 'active'; value = $false }) }

# Replace (PUT) from a file
Invoke-RestMethod -Method Put -Uri "$B/Users/$uid" -Headers $H -ContentType $CT `
    -Body ([IO.File]::ReadAllBytes("$PWD\user.json"))

# Delete
Invoke-RestMethod -Method Delete -Uri "$B/Users/$uid" -Headers $H
```

### Groups

```powershell
# List, find, get
Invoke-RestMethod -Uri "$B/Groups?excludedAttributes=members" -Headers $H
$f = [Uri]::EscapeDataString('displayName eq "VPN Users"')
$gid = (Invoke-RestMethod -Uri "$B/Groups?filter=$f" -Headers $H).Resources[0].id
Invoke-RestMethod -Uri "$B/Groups/$gid" -Headers $H

# Create
Send-Scim POST Groups @{ schemas = @('urn:ietf:params:scim:schemas:core:2.0:Group'); displayName = 'VPN Users' }

# Add members
Send-Scim PATCH "Groups/$gid" @{ schemas = @($PatchOp)
    Operations = @(@{ op = 'add'; path = 'members'; value = @(@{ value = $uid }) }) }

# Remove a member
Send-Scim PATCH "Groups/$gid" @{ schemas = @($PatchOp)
    Operations = @(@{ op = 'remove'; path = "members[value eq `"$uid`"]" }) }

# Delete
Invoke-RestMethod -Method Delete -Uri "$B/Groups/$gid" -Headers $H
```

### curl.exe on Windows

Windows 10 1803+ ships `curl.exe`. In **Windows PowerShell 5.1**, `curl` is an alias for
`Invoke-WebRequest`, so always type `curl.exe`. Quoting inline JSON in PowerShell is error-prone,
so put request bodies in a file and send them with `--data-binary @file`:

```powershell
curl.exe -sS -H "Authorization: Bearer $env:SCIM_TOKEN" -H 'Accept: application/scim+json' "$B/Users/$uid"
curl.exe -sS -H "Authorization: Bearer $env:SCIM_TOKEN" -H 'Content-Type: application/scim+json' `
         -X PATCH --data-binary '@patch.json' "$B/Groups/$gid"
curl.exe -sS -H "Authorization: Bearer $env:SCIM_TOKEN" -X DELETE -w '%{http_code}\n' "$B/Users/$uid"
```

In `cmd.exe`, use `%SCIM_TOKEN%` and double quotes.

## 5. SCIM reference

### Endpoints and methods

| Method | Path | Result |
|---|---|---|
| `GET` | `/Users`, `/Groups` | `200` ListResponse (`totalResults`, `startIndex`, `itemsPerPage`, `Resources[]`) |
| `GET` | `/Users/{id}`, `/Groups/{id}` | `200` resource, `404` if not found |
| `POST` | `/Users`, `/Groups` | `201` with the created resource (incl. `id`), `409` if `userName`/`displayName` already exists |
| `PUT` | `/Users/{id}`, `/Groups/{id}` | `200`. Full replace |
| `PATCH` | `/Users/{id}`, `/Groups/{id}` | `200` with the resource, or `204` |
| `DELETE` | `/Users/{id}`, `/Groups/{id}` | `204` |
| `POST` | `/.search` / `/Users/.search` | Search with the query in the body (keeps filters out of URLs/logs), if supported |
| `POST` | `/Bulk` | Many operations in one request, if `bulk.supported` is true |

### Filter syntax ([RFC 7644 §3.4.2.2](https://datatracker.ietf.org/doc/html/rfc7644#section-3.4.2.2))

Operators: `eq ne co sw ew gt ge lt le pr`, joined with `and` / `or` / `not`. Group with `( )`.
String values are in double quotes.

```
userName eq "alice@example.com"
emails[type eq "work" and value co "@example.com"]
name.familyName sw "Sm" and active eq true
meta.lastModified gt "2026-01-01T00:00:00Z"
externalId pr
```

Many servers support only a subset of these, often just `eq` on `userName`, `externalId`,
`displayName` and `id`. Check `filter.supported` in `/ServiceProviderConfig`. An unsupported filter
returns `400` with `"scimType": "invalidFilter"`.

### Paging

`startIndex` is **1-based**. `count` is the page size. The server may cap it at `filter.maxResults`.
Keep fetching until `startIndex + itemsPerPage > totalResults`:

```bash
s=1; while :; do
  page=$(./scim.sh users list --start $s --count 100 2>/dev/null)
  echo "$page" | jq -r '.Resources[] | [.id, .userName] | @tsv'
  n=$(echo "$page" | jq '.itemsPerPage // (.Resources|length)'); t=$(echo "$page" | jq .totalResults)
  (( n == 0 || s + n > t )) && break; s=$((s + n))
done
```

```powershell
$s = 1; do {
    $p = .\scim.ps1 users list -StartIndex $s -Count 100 -AsObject 6>$null
    $p.Resources | Select-Object id, userName
    $s += @($p.Resources).Count
} while (@($p.Resources).Count -gt 0 -and $s -le $p.totalResults)
```

### PATCH operations

```json
{
  "schemas": ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
  "Operations": [
    { "op": "replace", "path": "active", "value": false },
    { "op": "replace", "path": "name.givenName", "value": "Ally" },
    { "op": "replace", "path": "emails[type eq \"work\"].value", "value": "ally@example.com" },
    { "op": "add",     "path": "phoneNumbers", "value": [{ "value": "+44 20 7946 0000", "type": "work" }] },
    { "op": "remove",  "path": "title" }
  ]
}
```

`op` is `add`, `replace` or `remove`. Some servers (for example ones built for Microsoft Entra ID
provisioning) send or expect `"Add"` / `"Replace"` with a capital letter, or a `replace` with no
`path` and an object `value`, like `{"op":"replace","value":{"active":false}}`. If a standard PATCH
is rejected, try that form with `users patch --json`.

## 6. Troubleshooting

| Status | Meaning / what to check |
|---|---|
| `401 Unauthorized` | Token missing, expired or wrong. Check that there is exactly one space after `Bearer`, and no trailing newline when the token came from a file (`tr -d '\r\n'`) |
| `403 Forbidden` | Token is valid but lacks permission (read-only token, or the client isn't allowed this resource) |
| `404 Not Found` on everything | Wrong `SCIM_URL`. It must end before `/Users`. Try `.../scim/v2`, `.../scim`, `.../api/scim/v2` |
| `404` for one id | Use the server's `id`, not `userName` or `externalId`. Look it up with `users find` |
| `400 invalidFilter` | Filter syntax or attribute not supported. Quote string values: `userName eq "x"` |
| `400 invalidSyntax` / `invalidValue` | JSON body wrong. Check `schemas`, attribute names (case-sensitive in some servers), types |
| `409 uniqueness` | A user/group with that `userName`/`displayName` already exists. `find` it and PATCH instead |
| `415 Unsupported Media Type` | The server wants `Content-Type: application/json`. Change `CT` at the top of the script |
| TLS errors | Self-signed test server: set `SCIM_INSECURE=1` (or `curl -k`). On 5.1, make sure TLS 1.2 is on (the script does this) |

Add `-v` to curl, or `-Verbose` to `Invoke-RestMethod`, to see the full request and response.
**Don't paste that output anywhere public: it contains the token.**
