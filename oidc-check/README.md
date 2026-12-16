# oidc-check

See what the DualShield SSO **token** and **userinfo** endpoints return for a real login, using the
OIDC authorization code flow. For setting up OIDC in DualShield, see [`oidc/`](../oidc/README.md).

There are two ways to do it:

1. **Helper script.** `oidc-check.ps1` opens the login page, catches the redirect on `localhost` and prints everything.
2. **By hand.** A browser and two PowerShell calls. [See below](#2-by-hand).

| File | Purpose |
|---|---|
| `oidc-check.ps1` | PowerShell 7.5+ script, no modules needed |

> The output contains live tokens. Remove them before pasting it into a ticket or chat.

## 1. Helper script

**Before the first run**, register `http://localhost:8765/cb` as a redirect URI on the OIDC client in DualShield.

```powershell
.\oidc-check.ps1 -BaseUrl https://sso.example.com:8074 -ClientId my-client-id
```

The script:

1. Asks for the client secret, so it stays out of your command history.
2. Opens the login page in the browser and waits for the redirect.
3. Exchanges the code at `/token` and prints the status and response.
4. Decodes the ID token and access token.
5. Calls `/userinfo` and prints the response, decoding it too if it is a signed JWT.

If an endpoint returns an error, the status and body are printed before the script stops.

| Parameter | Default | Notes |
|---|---|---|
| `-BaseUrl` | (required) | Scheme, host and port only. `/sso/v1/authc/oauth/connect` is added by the script |
| `-ClientId` | (required) | |
| `-ClientSecret` | prompts | A `SecureString` |
| `-Scope` | `openid profile email` | |
| `-Port` | `8765` | The registered redirect URI must use the same port |
| `-TimeoutSeconds` | `180` | How long to wait for the login |
| `-Refresh` | off | Also tests the refresh token grant |
| `-NoBrowser` | off | Only prints the login URL, e.g. to log in as another user in a private window |

If Windows blocks the script ("running scripts is disabled"), allow it for the current session only:
`Set-ExecutionPolicy -Scope Process Bypass`.

**Limits**

- For testing only: it skips TLS certificate checks and does not verify token signatures.
- It does not send PKCE parameters, so it won't work with a client that requires PKCE.

## 2. By hand

**Get a code.** Open this in a browser and log in. The redirect URI must be registered on the client.

```
https://<host>:8074/sso/v1/authc/oauth/connect/authorize?client_id=<CLIENT_ID>&redirect_uri=<URL_ENCODED_REDIRECT_URI>&scope=openid%20profile%20email&response_type=code&response_mode=query&state=abc&nonce=xyz
```

Copy the `code` value from the address bar after the redirect. It doesn't matter if that page fails to
load. If an application is running behind the redirect URI, it may use the code before you do.

**Call both endpoints** (PowerShell 7+):

```powershell
$base = "https://<host>:8074/sso/v1/authc/oauth/connect"

$t = Invoke-RestMethod "$base/token" -Method Post -SkipCertificateCheck -Body @{
  grant_type    = "authorization_code"
  code          = "<CODE>"
  redirect_uri  = "<REDIRECT_URI>"   # not URL-encoded here
  client_id     = "<CLIENT_ID>"
  client_secret = "<CLIENT_SECRET>"
}
$t | Format-List

Invoke-RestMethod "$base/userinfo" -SkipCertificateCheck -Headers @{
  Authorization = "Bearer $($t.access_token)"
} | ConvertTo-Json -Depth 10
```

**Decode a token locally:**

```powershell
function Show-Jwt($jwt) {
  $p = $jwt.Split('.')[1].Replace('-','+').Replace('_','/')
  $p = $p.PadRight($p.Length + (4 - $p.Length % 4) % 4, '=')
  [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p)) | ConvertFrom-Json | ConvertTo-Json -Depth 10
}
Show-Jwt $t.id_token
Show-Jwt $t.access_token
```

## 3. Troubleshooting

| Symptom | Meaning / what to check |
|---|---|
| `No redirect to http://localhost:8765/cb` | The login wasn't finished in time, or the redirect URI isn't registered on the client |
| `invalid_grant` from `/token` | The code was rejected, for example already used or expired. Log in again |
| `unauthorized_client` from `/token` | Wrong client ID or secret, or the secret has expired |
| `access_denied` from `/userinfo` | The access token was revoked or not found, or its issuer doesn't match the IdP configuration |
| Userinfo is a long `xxx.yyy.zzz` string | The client has a userinfo signing algorithm set, so the response is a signed JWT. The script decodes it; by hand, use `Show-Jwt` |
