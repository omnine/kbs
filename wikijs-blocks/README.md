# Wiki.js custom blocks

## block-include-section

Includes one section of another wiki page, like Confluence's Excerpt Include. It's based on Wiki.js 3's
built-in `block-include` (`blocks/block-include/component.js`, branch `scarlett`).

```markdown
::block-include-section{path="manuals/dualshield/6/install" section="install-the-agent"}
::
```

| Prop | Required | Meaning |
|---|---|---|
| `path` | yes | Page to include from, no leading slash |
| `section` | yes | The heading's anchor (as in the page URL after `#`), or the heading's text |
| `locale` | no | Defaults to the current page's locale |
| `showHeading` | no | Also draw the section's heading (without its id) |

A section runs from the heading to the next heading of the same or higher level. The block fetches
the page's rendered HTML the same way `block-include` does. Wiki.js gives every heading an id
(`slugifyHeading` in `backend/models/rendering.ts`), and `section.js` keeps a copy of that rule, so if
Wiki.js changes it, update `section.js` too.

Limits:
- A section of the same page can't be included (link to it instead).
- A renamed heading gives a visible error.
- Tab titles aren't sections.
- The included text isn't counted in Wiki.js search for the including page.

### Install

Upload `block-include-section.wkblock` under **Administration → Content Blocks → Install Block...**,
then enable it. Re-uploading a newer version upgrades it in place.

### Build

The block has to be built inside a Wiki.js checkout:

```bash
git clone --depth 1 -b scarlett https://github.com/requarks/wiki.git && cd wiki/blocks
cp -r /path/wikijs-blocks/block-include-section .
npm ci
npm run package -- block-include-section   # -> packages/block-include-section.wkblock
```

Node must be 22.22.2+, 24.15+ or 26+. The package also reads `../backend/package.json`. On Windows the
Wiki.js rollup config breaks because of backslash paths. Build on Linux, or add `posix: true` to its
`glob.sync` options and normalise `id` to `/` in its `transform` hooks.

Bump `version` in the component's `static definition` for each release.

### Test

```bash
cd block-include-section && npm i --no-save jsdom && node --test section.test.mjs
```
