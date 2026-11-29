#!/usr/bin/env python3
"""Search, read, create and update pages in a self-hosted Wiki.js 3.x through its REST API (/_api).

Python 3.8+, standard library only. Works on Linux, macOS and Windows.
Optional: `pip install markdown` for a local HTML render when the server has no
Puppeteer extension (see README).

Reads from environment variables:
  WIKIJS_URL    base URL, e.g. https://wiki.example.com
  WIKIJS_TOKEN  personal access token with the pages:write scope
                (Profile -> Personal Access Tokens). A system API key cannot save pages.

Commands:
  info    [--path P]                         site details, and your permissions at a path
  search  [QUERY] [--under P] [--tags T]     full-text search
  get     --path P | --id ID [--out FILE]    page metadata and markdown source
  create  --path P --title T --content-file F [--dry-run]
  update  --path P | --id ID [--content-file F] [--title T] ... [--dry-run]

Run `wikijs_page.py <command> --help` for each command's options.
"""
import argparse
import difflib
import html
import json
import os
import re
import sys
import unicodedata
import urllib.error
import urllib.parse
import urllib.request


def die(msg):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(1)


class ApiError(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status
        self.message = message


class Client:
    def __init__(self, base, token):
        self.base = base.rstrip("/")
        self.headers = {"Authorization": f"Bearer {token}", "Accept": "application/json"}

    def call(self, method, path, body=None):
        data = None
        headers = dict(self.headers)
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            headers["Content-Type"] = "application/json; charset=utf-8"
        req = urllib.request.Request(f"{self.base}/_api{path}", data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req) as resp:
                raw = resp.read().decode("utf-8")
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as e:
            raw = e.read().decode("utf-8", "replace")
            try:
                msg = json.loads(raw).get("message") or raw
            except ValueError:
                msg = raw
            raise ApiError(e.code, msg)
        except urllib.error.URLError as e:
            die(f"Cannot reach {self.base}: {e.reason}")

    def must(self, method, path, body=None):
        try:
            return self.call(method, path, body)
        except ApiError as e:
            api_die(e, method, path)


def api_die(e, method, path):
    hint = {
        401: " (token missing, wrong, expired or revoked; a system API key cannot save pages, use a personal access token)",
        403: " (the token lacks the pages:write scope, or your groups' page rules don't allow this at this path)",
    }.get(e.status, "")
    die(f"Wiki.js API error ({method} /_api{path}) HTTP {e.status}: {e.message}{hint}")


# ---------------------------------------------------------------- helpers

def imul(a, b):
    return (a * b) & 0xFFFFFFFF


def path_hash(s, seed=0):
    """Port of Wiki.js generatePathHash (cyrb53 over UTF-16 code units)."""
    h1 = 0xDEADBEEF ^ seed
    h2 = 0x41C6CE57 ^ seed
    units = s.encode("utf-16-le")
    for i in range(0, len(units), 2):
        ch = units[i] | (units[i + 1] << 8)
        h1 = imul(h1 ^ ch, 2654435761)
        h2 = imul(h2 ^ ch, 1597334677)
    h1 = imul(h1 ^ (h1 >> 16), 2246822507)
    h1 ^= imul(h2 ^ (h2 >> 13), 3266489909)
    h2 = imul(h2 ^ (h2 >> 16), 2246822507)
    h2 ^= imul(h1 ^ (h1 >> 13), 3266489909)
    return format(4294967296 * (2097151 & h2) + h1, "x")


def normalize_path(p):
    """How Wiki.js stores a page path: no outer slashes, lowercase, spaces/underscores -> hyphens."""
    p = p.strip().strip("/")
    p = re.sub(r"[\s_]+", "-", p).lower()
    return unicodedata.normalize("NFC", p)


def split_tags(groups):
    return [t.strip() for g in (groups or []) for t in g.split(",") if t.strip()]


def read_text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def local_render(markdown_text):
    """HTML from python-markdown if it is installed, else None."""
    try:
        import markdown  # type: ignore
    except ImportError:
        return None
    return markdown.markdown(markdown_text, extensions=["extra", "sane_lists", "toc"])


def render_for(args, content, editor):
    """The HTML to send with a content change: --render-file, else python-markdown, else None."""
    if getattr(args, "render_file", None):
        return read_text(args.render_file)
    if editor == "markdown" and not getattr(args, "no_local_render", False):
        return local_render(content)
    return None


def queue_render(c, site_id, page_id, sent_html):
    """Ask the server to render the page from its source (needs the Puppeteer extension)."""
    path = f"/sites/{site_id}/pages/{page_id}/render"
    try:
        c.call("POST", path)
        return "queued on the server (appears within seconds)"
    except ApiError as e:
        if e.status == 503 and sent_html:
            return ("used the HTML render sent with the page (server has no Puppeteer). "
                    "Open the page in the editor and save once to get the exact Wiki.js render.")
        if e.status == 503:
            return ("WARNING: NOT rendered. The server has no Puppeteer extension and no HTML render was "
                    "sent, so readers see the old (or an empty) page until someone opens it in the editor "
                    "and saves. Fix: `pip install markdown`, pass --render-file, or install Puppeteer on "
                    "the server.")
        return f"WARNING: render request failed (HTTP {e.status}: {e.message})"


def get_site(c, site):
    return c.must("GET", f"/sites/{urllib.parse.quote(site, safe='')}")


def site_locales(site):
    loc = site.get("locales")
    return loc if isinstance(loc, dict) else {}


def page_url(c, site, path, locale):
    locs = site_locales(site)
    prefixed = locale and (locs.get("forcePrefix") or locale != locs.get("primary"))
    return f"{c.base}/{locale}/{path}" if prefixed else f"{c.base}/{path}"


def fetch_page(c, site_id, page_id=None, path=None, locale=None, with_content=True, missing_ok=False):
    """GET a page by id, or by path (through its path hash)."""
    q = {}
    if with_content:
        q["withContent"] = "true"
    if locale:
        q["locale"] = locale
    if page_id:
        key = page_id
    else:
        key = path_hash(path or "home")
        q["path"] = path or ""
    url = f"/sites/{site_id}/pages/{key}" + (f"?{urllib.parse.urlencode(q)}" if q else "")
    try:
        return c.call("GET", url)
    except ApiError as e:
        if e.status == 404 and missing_ok:
            return None
        if e.status == 404:
            die(f"No page at {'id ' + page_id if page_id else repr(path)}"
                f"{' in locale ' + locale if locale else ''} (or you can't read it).")
        api_die(e, "GET", url)


def permissions_at(c, site_id, path, locale):
    body = {"path": path or "home"}
    if locale:
        body["locale"] = locale
    return c.must("POST", f"/sites/{site_id}/pages/userPermissions", body)


def print_meta(page, url):
    print(f"Id        : {page.get('id', '')}")
    print(f"Title     : {page.get('title', '')}")
    print(f"Path      : {page.get('path', '')}")
    print(f"Locale    : {page.get('locale', '')}")
    print(f"Desc      : {page.get('description') or ''}")
    print(f"Tags      : {', '.join(page.get('tags') or []) or '-'}")
    print(f"Editor    : {page.get('editor', '')}")
    print(f"State     : {page.get('publishState', '')}")
    print(f"UpdatedAt : {page.get('updatedAt', '')}")
    print(f"Author    : {page.get('authorName', '')}")
    if page.get("isEditLocked"):
        print("EditLock  : yes (the page is locked against edits)")
    print(f"Url       : {url}")


# ---------------------------------------------------------------- commands

def cmd_info(c, site, a):
    site_id = site["id"]
    print(f"Site     : {site.get('title', '')} ({site_id})")
    print(f"Hostname : {site.get('hostname', '')}")
    locs = site_locales(site)
    if locs:
        print(f"Locales  : primary={locs.get('primary', '')} active={','.join(locs.get('active') or [])}")
    if a.path:
        path = normalize_path(a.path)
        perms = permissions_at(c, site_id, path, a.locale)
        exists = fetch_page(c, site_id, path=path, locale=a.locale, with_content=False, missing_ok=True)
        print(f"Path     : {path} ({'exists' if exists else 'free'})")
        print(f"You may  : {', '.join(perms) if perms else '(nothing)'}")


def cmd_search(c, site, a):
    q = {"limit": str(a.limit), "offset": str(a.offset)}
    if a.query:
        q["query"] = a.query
    if a.under:
        q["path"] = normalize_path(a.under)
    tags = split_tags(a.tags)
    if tags:
        q["tags"] = ",".join(tags)
        q["tagsMatch"] = "any" if a.any_tag else "all"
    if a.locale:
        q["locales"] = a.locale
    if a.state:
        q["publishState"] = a.state
    if a.order:
        q["orderBy"] = a.order
    if not (a.query or a.under or tags):
        die("Give a search query, --under or --tags.")
    res = c.must("GET", f"/sites/{site['id']}/pages/search?{urllib.parse.urlencode(q)}")
    results = res.get("results") or []
    total = res.get("totalHits", len(results))
    if a.json:
        print(json.dumps(res, indent=2, ensure_ascii=False))
        return
    print(f"{total} match(es){f', showing {len(results)}' if total > len(results) else ''}")
    for r in results:
        print()
        print(f"- {r.get('title', '')}")
        print(f"  path: {r.get('path', '')}  locale: {r.get('locale', '')}  id: {r.get('id', '')}")
        print(f"  updated: {r.get('updatedAt', '')}  tags: {', '.join(r.get('tags') or []) or '-'}")
        if r.get("description"):
            print(f"  {r['description']}")
        if r.get("highlight"):
            hl = html.unescape(re.sub(r"</?b>", "**", r["highlight"]))
            print(f"  ... {' '.join(hl.split())} ...")


def cmd_get(c, site, a):
    path = normalize_path(a.path) if a.path else None
    page = fetch_page(c, site["id"], page_id=a.id, path=path, locale=a.locale)
    content = page.get("content")
    if a.out:
        if content is None:
            die("The server didn't return the source: you may lack read:source on this page.")
        with open(a.out, "w", encoding="utf-8", newline="") as f:
            f.write(content)
    if a.json:
        print(json.dumps(page, indent=2, ensure_ascii=False))
        return
    print_meta(page, page_url(c, site, page.get("path", ""), page.get("locale", "")))
    if a.out:
        print(f"Source    : written to {a.out} ({len(content)} chars)")
    elif not a.meta_only:
        print("----- source -----")
        print(content if content is not None else "(source not returned: you may lack read:source)")


def cmd_create(c, site, a):
    site_id = site["id"]
    content = read_text(a.content_file) if a.content_file else a.content
    if not content or not content.strip():
        die("Page content is empty: pass --content or --content-file.")
    tags = split_tags(a.tags)
    path = normalize_path(a.path)

    if a.dry_run:
        problems = []
        perms = permissions_at(c, site_id, path, a.locale)
        if "write:pages" not in perms:
            problems.append("you don't have write:pages at this path")
        if tags and "write:tags" not in perms:
            problems.append("you don't have write:tags at this path, so tags would be refused")
        if fetch_page(c, site_id, path=path, locale=a.locale, with_content=False, missing_ok=True):
            problems.append("a page already exists at this path (use `update` to change it)")
        print(f"Site     : {site.get('title', '')} ({site_id})")
        print(f"Path     : {path}")
        print(f"Title    : {a.title}")
        print(f"Tags     : {', '.join(tags) or '-'}")
        print(f"State    : {'draft' if a.draft else 'published'}")
        if problems:
            print("NOT READY:")
            for p in problems:
                print(f"  - {p}")
            sys.exit(1)
        print("READY - nothing created.")
        return

    body = {"path": path, "title": a.title, "editor": a.editor, "content": content,
            "publishState": "draft" if a.draft else "published"}
    if a.description:
        body["description"] = a.description
    if a.locale:
        body["locale"] = a.locale
    if tags:
        body["tags"] = tags
    html_render = render_for(a, content, a.editor)
    if html_render is not None:
        body["render"] = html_render

    res = c.must("POST", f"/sites/{site_id}/pages", body)
    page = res.get("page") or {}
    note = queue_render(c, site_id, page.get("id"), html_render is not None)
    locale = page.get("locale") or a.locale or ""
    print(f"Id       : {page.get('id')}")
    print(f"Title    : {page.get('title', a.title)}")
    print(f"Path     : {page.get('path', path)}")
    print(f"Locale   : {locale}")
    print(f"State    : {page.get('publishState', body['publishState'])}")
    print(f"Render   : {note}")
    print(f"Url      : {page_url(c, site, page.get('path', path), locale)}")


def cmd_update(c, site, a):
    site_id = site["id"]
    path = normalize_path(a.path) if a.path else None
    cur = fetch_page(c, site_id, page_id=a.id, path=path, locale=a.locale)
    page_id = cur["id"]

    if cur.get("isEditLocked"):
        die("This page is locked against edits (edit lock). An admin has to unlock it first.")
    if a.expect_updated_at and a.expect_updated_at != cur.get("updatedAt"):
        die(f"The page changed since you read it (now updatedAt={cur.get('updatedAt')}, "
            f"by {cur.get('authorName', '?')}). Run `get` again and redo the edit on the new version.")

    patch = {}
    content = None
    if a.content_file or a.content is not None:
        content = read_text(a.content_file) if a.content_file else a.content
        if not content.strip():
            die("New content is empty.")
        if content != (cur.get("content") or ""):
            patch["content"] = content
    if a.title is not None and a.title != cur.get("title"):
        patch["title"] = a.title
    if a.description is not None and a.description != (cur.get("description") or ""):
        patch["description"] = a.description

    tags = list(cur.get("tags") or [])
    if a.tags is not None:
        tags = split_tags(a.tags)
    for t in split_tags(a.add_tags):
        if t not in tags:
            tags.append(t)
    drop = set(split_tags(a.remove_tags))
    tags = [t for t in tags if t not in drop]
    if tags != list(cur.get("tags") or []):
        patch["tags"] = tags

    if a.draft and cur.get("publishState") != "draft":
        patch["publishState"] = "draft"
    if a.publish and cur.get("publishState") != "published":
        patch["publishState"] = "published"

    if not patch:
        print("Nothing to change: the page already looks like that.")
        return

    if a.dry_run:
        problems = []
        perms = permissions_at(c, site_id, cur.get("path", ""), cur.get("locale"))
        if "write:pages" not in perms:
            problems.append("you don't have write:pages on this page")
        if "tags" in patch and "write:tags" not in perms:
            problems.append("you don't have write:tags on this page, so the tag change would be refused")
        print(f"Page     : {cur.get('title', '')} ({cur.get('path', '')}, {page_id})")
        print(f"Updated  : {cur.get('updatedAt', '')} by {cur.get('authorName', '')}")
        for k in ("title", "description", "publishState"):
            if k in patch:
                print(f"{k:<9}: {cur.get(k) or ''!r} -> {patch[k]!r}")
        if "tags" in patch:
            print(f"tags     : {', '.join(cur.get('tags') or []) or '-'} -> {', '.join(tags) or '-'}")
        if "content" in patch:
            diff = list(difflib.unified_diff((cur.get("content") or "").splitlines(),
                                             content.splitlines(), "current", "new", lineterm="", n=2))
            added = sum(1 for l in diff if l.startswith("+") and not l.startswith("+++"))
            removed = sum(1 for l in diff if l.startswith("-") and not l.startswith("---"))
            print(f"content  : +{added} / -{removed} lines")
            print("\n".join(diff))
        if problems:
            print("NOT READY:")
            for p in problems:
                print(f"  - {p}")
            sys.exit(1)
        print(f"READY - nothing changed. Pass --expect-updated-at {cur.get('updatedAt')} on the real "
              f"update to refuse it if someone edits the page in between.")
        return

    if a.reason:
        patch["reasonForChange"] = a.reason
    html_render = None
    if "content" in patch:
        # Without a render the server keeps the OLD html: send one, then queue a server render.
        html_render = render_for(a, content, cur.get("editor", "markdown"))
        if html_render is not None:
            patch["render"] = html_render

    res = c.must("PATCH", f"/sites/{site_id}/pages/{page_id}", patch)
    page = res.get("page") or {}
    note = queue_render(c, site_id, page_id, html_render is not None) if "content" in patch else "unchanged (content not edited)"
    changed = [k for k in patch if k not in ("render", "reasonForChange")]
    print(f"Id       : {page_id}")
    print(f"Title    : {page.get('title', cur.get('title'))}")
    print(f"Changed  : {', '.join(changed)}")
    print(f"Updated  : {page.get('updatedAt', '')}")
    print(f"Render   : {note}")
    print(f"Url      : {page_url(c, site, page.get('path', cur.get('path', '')), page.get('locale', cur.get('locale', '')))}")


# ---------------------------------------------------------------- CLI

def main():
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")
        except (AttributeError, ValueError):
            pass
    ap = argparse.ArgumentParser(description="Search, read, create and update Wiki.js 3.x pages.")
    ap.add_argument("--site", default="current",
                    help="site id or hostname; default: the site that answers on WIKIJS_URL's hostname")
    sub = ap.add_subparsers(dest="cmd", required=True)

    def target(p, required=True):
        g = p.add_mutually_exclusive_group(required=required)
        g.add_argument("--path", help="page path, e.g. guides/vpn-setup")
        g.add_argument("--id", help="page id (uuid)")
        p.add_argument("--locale", help="defaults to the site's primary locale")

    def render_opts(p):
        p.add_argument("--render-file", help="HTML render to send (used when the server has no Puppeteer)")
        p.add_argument("--no-local-render", action="store_true",
                       help="don't send a python-markdown render; rely on the server's renderer only")

    p = sub.add_parser("info", help="site details, and your permissions at --path")
    p.add_argument("--path")
    p.add_argument("--locale")

    p = sub.add_parser("search", help="full-text search")
    p.add_argument("query", nargs="?", help='free text; supports "quoted phrases", or, -exclusions')
    p.add_argument("--under", help="only pages whose path starts with this")
    p.add_argument("--tags", action="append", help="comma-separated; pages must carry all of them")
    p.add_argument("--any-tag", action="store_true", help="match pages carrying any of --tags")
    p.add_argument("--locale", help="comma-separated locales; all when absent")
    p.add_argument("--state", choices=["draft", "published", "scheduled"])
    p.add_argument("--order", choices=["relevancy", "id", "path", "title", "createdAt", "updatedAt"],
                   help="default relevancy")
    p.add_argument("--limit", type=int, default=10, help="1-100, default 10")
    p.add_argument("--offset", type=int, default=0)
    p.add_argument("--json", action="store_true", help="raw JSON response")

    p = sub.add_parser("get", help="page metadata and markdown source")
    target(p)
    p.add_argument("--out", help="write the source to this file (for editing) instead of printing it")
    p.add_argument("--meta-only", action="store_true", help="don't print the source")
    p.add_argument("--json", action="store_true", help="raw JSON response")

    p = sub.add_parser("create", help="create a page")
    p.add_argument("--path", required=True)
    p.add_argument("--title", required=True)
    g = p.add_mutually_exclusive_group(required=True)
    g.add_argument("--content")
    g.add_argument("--content-file")
    p.add_argument("--description")
    p.add_argument("--tags", action="append", help="comma-separated; may be repeated")
    p.add_argument("--locale")
    p.add_argument("--editor", default="markdown")
    p.add_argument("--draft", action="store_true")
    render_opts(p)
    p.add_argument("--dry-run", action="store_true", help="check site, permissions and path; create nothing")

    p = sub.add_parser("update", help="update an existing page (only the fields you pass)")
    target(p)
    g = p.add_mutually_exclusive_group()
    g.add_argument("--content", help="the WHOLE new source (not a fragment)")
    g.add_argument("--content-file", help="file with the WHOLE new source")
    p.add_argument("--title")
    p.add_argument("--description")
    p.add_argument("--tags", action="append", help="replace all tags (comma-separated)")
    p.add_argument("--add-tags", action="append")
    p.add_argument("--remove-tags", action="append")
    s = p.add_mutually_exclusive_group()
    s.add_argument("--draft", action="store_true", help="unpublish (set to draft)")
    s.add_argument("--publish", action="store_true", help="publish a draft")
    p.add_argument("--reason", help="reason for change, recorded in the page history")
    p.add_argument("--expect-updated-at",
                   help="refuse if the page's updatedAt isn't this (someone else edited it meanwhile)")
    render_opts(p)
    p.add_argument("--dry-run", action="store_true", help="show what would change, with a diff; change nothing")

    a = ap.parse_args()

    base = os.environ.get("WIKIJS_URL")
    token = os.environ.get("WIKIJS_TOKEN")
    if not base or not token:
        die("Set WIKIJS_URL and WIKIJS_TOKEN environment variables first.")
    c = Client(base, token)
    site = get_site(c, a.site)
    {"info": cmd_info, "search": cmd_search, "get": cmd_get,
     "create": cmd_create, "update": cmd_update}[a.cmd](c, site, a)


if __name__ == "__main__":
    main()
