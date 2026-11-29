# wikijs-page

A [Claude Code](https://claude.com/claude-code) skill that **searches, reads, creates and updates** pages
in a self-hosted [Wiki.js](https://js.wiki/) **3.x** wiki through its REST API. Built and checked against
the Wiki.js **3.5.0** source.

Things you can ask Claude:

- *"Find the wiki page about the RADIUS proxy"* → search
- *"Show me guides/vpn"* → read
- *"Update the VPN page with the new gateway address 10.1.2.3"* → read, edit, diff, confirm, update
- *"Tag all the SymmetricDS pages with `replication`"* → search, then update tags
- *"Write up the SymmetricDS initial-load fix as a wiki page under guides/sds"* → create

Or run `/wikijs-page <what to do>`.

Works on **Linux, macOS and Windows**: the helper is a single Python 3.8+ script that uses only the
standard library.

> Wiki.js 2.x has a different (GraphQL) API. This skill is for 3.x only.

## Files

| File | Purpose |
|---|---|
| `SKILL.md` | The skill definition: frontmatter (name, trigger description, allowed tools) and the instructions Claude follows |
| `scripts/wikijs_page.py` | Helper that does the API work, with `info`, `search`, `get`, `create` and `update` commands |

## Install

Copy this folder into your Claude Code skills directory:

```bash
# Linux/macOS, personal: available in every project
mkdir -p ~/.claude/skills && cp -r wikijs-page ~/.claude/skills/
```

```powershell
# Windows, personal
Copy-Item -Recurse wikijs-page "$HOME\.claude\skills\"
```

For a project-level install, copy it to `.claude/skills/` in the repo instead and change the script
path in `SKILL.md`. The README is ignored by Claude Code.

Optional, recommended when the server has no Puppeteer extension (see [Rendering](#rendering)):

```bash
pip install markdown
```

## Configuration

| Variable | Value |
|---|---|
| `WIKIJS_URL` | Base URL, e.g. `https://wiki.example.com` |
| `WIKIJS_TOKEN` | Personal access token with the **`pages:write`** scope (`pages:read` is enough for search and read) |

### Getting a token

In Wiki.js, open your profile menu → **Personal Access Tokens** → create one with the
`pages:write` scope. Personal access tokens must be enabled by an admin under
**Administration → Authentication**.

Use a **personal** token, not a system API key from Administration → API Keys. Wiki.js records a user
as the author of every page, and a system key acts for groups rather than a user, so page saves
with one fail with 401. The token acts as you: your groups and page rules decide what it may read
and where it may write.

Set the variables yourself, outside the chat, so the token never appears in the conversation:

```bash
# Linux/macOS: ~/.bashrc, ~/.zshrc or ~/.profile
export WIKIJS_URL="https://wiki.example.com"
export WIKIJS_TOKEN="<token>"
```

```powershell
# Windows
[Environment]::SetEnvironmentVariable("WIKIJS_URL", "https://wiki.example.com", "User")
[Environment]::SetEnvironmentVariable("WIKIJS_TOKEN", "<token>", "User")
```

Restart the terminal and Claude Code afterwards.

## Commands

```bash
s=./scripts/wikijs_page.py   # python on Windows, python3 elsewhere

python3 "$s" info --path guides/vpn
python3 "$s" search '"site to site" -l2tp' --under guides --tags vpn --limit 20
python3 "$s" get --path guides/vpn --out vpn.md
python3 "$s" update --path guides/vpn --content-file vpn.md --add-tags ikev2 --dry-run
python3 "$s" update --path guides/vpn --content-file vpn.md --add-tags ikev2 \
  --reason "New gateway address" --expect-updated-at 2026-11-20T10:00:00.000Z
python3 "$s" create --path guides/sds-initial-load --title "SymmetricDS initial load" \
  --content-file sds.md --tags symmetricds --dry-run
```

`--site <id|hostname>` goes before the command when the wiki hosts several sites. Pages are addressed by
`--path` or `--id`, plus `--locale` for a translation.

| Command | Options |
|---|---|
| `info` | `--path`, `--locale`: site details, whether the path is taken, your permissions there |
| `search [QUERY]` | `--under` path prefix, `--tags a,b` (all) with `--any-tag` for any, `--locale`, `--state draft\|published\|scheduled`, `--order relevancy\|title\|path\|createdAt\|updatedAt\|id`, `--limit` (default 10, max 100), `--offset`, `--json` |
| `get` | `--path`/`--id`, `--locale`, `--out FILE` (write source to a file), `--meta-only`, `--json` |
| `create` | `--path`, `--title`, `--content`/`--content-file`, `--description`, `--tags`, `--locale`, `--editor`, `--draft`, `--render-file`, `--no-local-render`, `--dry-run` |
| `update` | `--path`/`--id`, `--locale`, `--content`/`--content-file` (whole new source), `--title`, `--description`, `--tags` (replace), `--add-tags`, `--remove-tags`, `--draft`/`--publish`, `--reason`, `--expect-updated-at`, `--render-file`, `--no-local-render`, `--dry-run` |

## How it works

All calls go to `<WIKIJS_URL>/_api` with `Authorization: Bearer <token>`.

| Step | Endpoint |
|---|---|
| Site lookup | `GET /sites/current` (the site answering on the URL's hostname) or `GET /sites/{id\|hostname}` |
| Search | `GET /sites/{site}/pages/search?query=&path=&tags=&tagsMatch=&locales=&publishState=&orderBy=&limit=&offset=` |
| Read | `GET /sites/{site}/pages/{id or path-hash}?withContent=true&locale=` |
| Permissions | `POST /sites/{site}/pages/userPermissions` |
| Create | `POST /sites/{site}/pages` |
| Update | `PATCH /sites/{site}/pages/{id}` with only the changed fields |
| Render | `POST /sites/{site}/pages/{id}/render` (queues a server-side render) |

A page is looked up by path through Wiki.js's cyrb53 path hash, ported to Python and checked against
the original JavaScript.

### Safe editing

The editing workflow in `SKILL.md` is built to avoid lost or unintended changes:

- **Read, edit, diff**: Claude downloads the source, edits the local file, and `update --dry-run` shows
  a unified diff against the live page before anything is sent.
- **Minimal patch**: `update` compares with the live page and sends only the fields that differ, so
  untouched fields (and other people's changes to them) are left alone.
- **Lost-update guard**: `PATCH` in Wiki.js has no version check. `--expect-updated-at` re-reads the page
  just before saving and refuses if its `updatedAt` moved, so an edit made in between isn't overwritten.
- **Edit locks**: a page locked against edits is refused with a clear message.
- **History**: `--reason` is recorded on the version in the page history, and every save there can be
  restored from the Wiki.js UI.

### Rendering

Wiki.js 3 turns markdown into HTML **in the browser editor**, not on the server. When content changes
through the API, readers keep seeing the old HTML (or nothing, for a new page) until something renders
it. Per the API, a `PATCH` with `content` but no `render` keeps the previous render. The script covers
this in two layers on both `create` and `update`:

| Server has Puppeteer extension | Local HTML sent | Result |
|---|---|---|
| yes | either | Server renders the page within seconds; identical to the editor's output |
| no | yes (`pip install markdown`, or `--render-file`) | Page shows the locally rendered HTML. Close to, but not exactly, the editor's output (no Wiki.js-specific blocks, diagrams or math). Open the page in the editor and save it once to get the exact render |
| no | no | Content is saved but readers see the **old** (or empty) page; the script prints a warning |

When `markdown` isn't installed, the skill tells Claude to write the HTML itself and pass it with
`--render-file`. The server sanitizes whatever HTML is sent against your permissions, so `render`
can't be used to inject scripts.

## Safety behaviour built into the skill

- Claude dry-runs every create and update and shows you the summary or diff before saving.
- Claude edits only what you asked for and keeps the rest of the page as it was.
- Claude never asks for the token in chat, never echoes it, and never passes it on a command line.
  The script reads it from the environment and sends it only in the `Authorization` header.
- When a search finds several possible pages, Claude asks which one rather than guessing.

## Troubleshooting

| Error | Cause |
|---|---|
| 401 | Token wrong, expired or revoked, or it's a system API key. Use a personal access token |
| 403 | Token lacks the scope, or your group page rules don't allow this at that path. Run `info --path <path>` |
| 404 on `get`/`update` | No page at that path in that locale, or you can't read it |
| 409 on `create` | A page already exists at that path in that locale |
| `The page changed since you read it` | Someone saved the page after your `get`. Read it again and redo the edit |
| `locked against edits` | The page has an edit lock. An admin has to remove it |
| 400 `pageInvalidPath` | Path contains characters other than letters, numbers, hyphens and slashes |
| `WARNING: NOT rendered` | No Puppeteer on the server and no HTML sent. `pip install markdown`, pass `--render-file`, or open the page in the editor and save it |

## References

- Your server's API docs (Swagger UI): `<WIKIJS_URL>/_api`
- Wiki.js source, `backend/api/pages.ts`: https://github.com/requarks/wiki/blob/3.5.0/backend/api/pages.ts
- Claude Code skills: https://docs.claude.com/en/docs/claude-code/skills
