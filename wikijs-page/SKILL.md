---
name: wikijs-page
description: Search, read, create and update pages in a self-hosted Wiki.js 3.x wiki through its REST API (/_api). Use when the user asks to find, search, look up, read, open, create, write, publish, edit, update, fix, append to, retag or unpublish a page, article, doc or how-to in Wiki.js (or "the wiki"), or runs /wikijs-page.
argument-hint: "<what to do, e.g. 'update guides/vpn with the new gateway address'>"
allowed-tools: Bash, PowerShell, Read, Write, Edit
---

# Wiki.js pages: search, read, create, update

Use the helper script `scripts/wikijs_page.py` in this skill's folder
(normally `~/.claude/skills/wikijs-page/scripts/wikijs_page.py`). It needs Python 3.8+ and only
the standard library, so it runs on Linux, macOS and Windows. Run it with `python3` on Linux/macOS
and `python` on Windows.

It targets **Wiki.js 3.x** (REST API under `/_api`). Wiki.js 2.x uses a different GraphQL API.

User arguments: $ARGUMENTS

## Prerequisites

Two environment variables:
- `WIKIJS_URL`: the base URL, e.g. `https://wiki.example.com`
- `WIKIJS_TOKEN`: a **personal access token** with the `pages:write` scope
  (Wiki.js → profile menu → Personal Access Tokens). `pages:read` is enough for `search` and `get`.
  A system API key (Administration → API Keys) can't save pages: Wiki.js records a user as each
  page's author, so it refuses saves from system keys with a 401.

If either is missing, the script stops. Tell the user to set it themselves:
```bash
# Linux/macOS: add to ~/.bashrc or ~/.profile, then open a new shell
export WIKIJS_URL="https://wiki.example.com"
export WIKIJS_TOKEN="<token>"
```
```powershell
# Windows
[Environment]::SetEnvironmentVariable("WIKIJS_TOKEN", "<token>", "User")
```
Never ask the user to paste the token into chat. Never echo the token, and never put it in a command line.

## Commands

```bash
s=~/.claude/skills/wikijs-page/scripts/wikijs_page.py

python3 "$s" info   [--path P]                                   # site, and your permissions at P
python3 "$s" search "ikev2 -l2tp" [--under guides] [--tags vpn]  # full-text search
python3 "$s" get    --path guides/vpn [--out /tmp/vpn.md]        # metadata + markdown source
python3 "$s" create --path P --title T --content-file F [--dry-run]
python3 "$s" update --path P --content-file F [--title T] [--add-tags x] [--dry-run]
```

Pages can be addressed by `--path` (lowercased; spaces and underscores become hyphens) or `--id`.
`--locale` picks a translation; default is the site's primary locale. `--site <id|hostname>` goes
before the command when the wiki hosts several sites.

## Finding a page

When the user names a topic rather than a path, run `search` first. It's Postgres full-text search:
quoted phrases, `or` and `-exclusions` work. Narrow with `--under <path prefix>` and
`--tags a,b` (all of them) or `--tags a,b --any-tag`. Results show path, id, tags, last update
and a highlighted excerpt. If several pages could be the one, show the candidates and ask which.
Don't guess.

## Editing an existing page

1. **Read it**: `get --path P --out <scratchpad>/page.md`. Note the `UpdatedAt` value it prints.
2. **Edit the file** with the Edit tool. Change only what the user asked for, and keep the rest of the
   page exactly as it was (wording, headings, link style, blank lines). Don't rewrite or "improve"
   surrounding text.
3. **Dry run**: `update --path P --content-file <scratchpad>/page.md [other changes] --dry-run`.
   It prints field changes and a unified diff of the content, and checks your permissions.
   Check that the diff contains only the intended change.
4. **Confirm**: show the user the diff (or a short summary of it, for long diffs) and wait for a yes,
   unless their request already said to go ahead. Edits change a shared wiki and notify watchers.
5. **Update** with `--expect-updated-at <UpdatedAt from step 1>` and a short `--reason`.
   If the script says the page changed since you read it, someone else edited it: go back to step 1
   and redo the change on the new version. Never force it.

`update` sends only fields that differ. `--content`/`--content-file` is always the **whole** new source,
never a fragment. Other options:

| Option | Effect |
|---|---|
| `--title`, `--description` | Replace |
| `--tags a,b` | Replace all tags |
| `--add-tags`, `--remove-tags` | Change individual tags (need the `write:tags` page permission) |
| `--draft` / `--publish` | Unpublish / publish |
| `--reason` | Reason for change, stored in the page history |
| `--expect-updated-at` | Refuse if the page changed since you read it |

A page with an edit lock can't be updated; the script says so. An admin has to unlock it.

## Creating a page

1. Collect path, title and content (markdown; write it to a scratchpad file and pass `--content-file`).
   Optional: `--description`, `--tags`, `--locale`, `--draft`. Ask only when path, title or content is
   missing. Write content only from what the user gave you or what's in the conversation or repo.
   Don't repeat the title as a `# heading` at the top: Wiki.js shows the title already.
2. `create … --dry-run` checks permissions and that the path is free. If a page is already there,
   offer to update it instead.
3. Confirm with a one-line summary (path, title, tags, published or draft) unless already told to go ahead.
4. Create, and report the URL.

## Rendering

Wiki.js renders markdown to HTML **in the browser editor**. When the content changes through the API,
the server keeps the old HTML (or none, for a new page) until something renders it. The script handles
this on both `create` and `update`:

1. It asks the server to render the page (`POST …/pages/{id}/render`). That works when the
   **Puppeteer extension** is installed on the server, and gives the exact editor output.
2. As a fallback it sends an HTML render along with the content: from the Python `markdown` package if
   it's installed, or from `--render-file` if given.

If the output says `WARNING: NOT rendered`, the server has no Puppeteer and no HTML was sent, so readers
still see the old version. To avoid that: before a content change, check `python3 -c "import markdown"`.
If that fails, write an HTML version of the **whole** new content to a scratchpad file (plain semantic
HTML: `h1`–`h6` with `id`s, `p`, `ul`/`ol`, `table`, `pre><code`, `a`, `strong`/`em`) and pass it with
`--render-file`. The HTML must say exactly what the markdown says. Report any `Render` warning to the user.

## Errors

- **401**: token missing, wrong, expired or revoked, or it's a system API key.
- **403**: the token lacks `pages:write` (or `pages:read`), or the user's group page rules don't allow
  this at that path. `info --path <path>` shows what the user may do there.
- **404** on `get`/`update`: no page at that path in that locale, or the user can't read it.
- **409** on `create`: a page already exists at that path.
- **400** `pageInvalidPath`: the path has characters other than letters, numbers, hyphens and slashes.

API reference: `<WIKIJS_URL>/_api` on the server (Swagger UI), or the source at
https://github.com/requarks/wiki (`backend/api/pages.ts`).
