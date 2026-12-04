/**
 * Cutting one section out of a page's rendered HTML.
 *
 * Kept apart from the component so it can be tested without a Wiki.js page around it.
 */

/**
 * The id Wiki.js gives a heading, from its text.
 *
 * A copy of `slugifyHeading` in Wiki.js `backend/models/rendering.ts` (and `frontend/src/helpers/toc.js`),
 * which is what `anchorHeadings` uses to set the `id` of every h1–h6 in a page's stored render. If
 * Wiki.js changes that rule, change this too.
 */
export function slugifyHeading(text) {
  return (
    text
      .toLowerCase()
      .trim()
      .replaceAll(/[^\p{L}\p{N}\s-]/gu, '')
      .replaceAll(/\s+/g, '-')
      .replaceAll(/-{2,}/g, '-')
      .replace(/^-+|-+$/g, '')
      .slice(0, 100) || 'section'
  )
}

const HEADING = /^H([1-6])$/

function headingLevel(el) {
  const m = HEADING.exec(el.tagName)
  return m ? Number(m[1]) : 0
}

/**
 * Find the heading a `section` prop names.
 *
 * Accepts the anchor as it appears in the page's URL (`install-the-agent`, with or without a leading
 * `#`), or the heading's text (`Install the Agent`), which is turned into the anchor the same way
 * Wiki.js does. The prop is only ever compared with ids — it never reaches anything that parses HTML.
 */
function findHeading(root, section) {
  const wanted = (section ?? '').trim().replace(/^#/, '')
  if (!wanted) {
    return null
  }
  const candidates = [wanted, slugifyHeading(wanted)]
  for (const el of root.querySelectorAll('h1, h2, h3, h4, h5, h6')) {
    if (candidates.includes(el.id)) {
      return el
    }
  }
  return null
}

/**
 * The HTML of one section of a rendered page, or null when the page has no such heading.
 *
 * The section runs from the heading to the next heading of the same or a higher level among its
 * siblings, which is the same span the page's table of contents treats as that section. A heading
 * inside a container (a tab, say) therefore ends where that container does.
 *
 * @param {Document} doc       the document to parse in (`document` in the browser)
 * @param {string}   html      the page's render, as the server sanitised it
 * @param {string}   section   the heading's anchor or text
 * @param {boolean}  withHeading  keep the heading itself
 */
export function cutSection(doc, html, section, withHeading = false) {
  const template = doc.createElement('template')
  template.innerHTML = html
  const start = findHeading(template.content, section)
  if (!start) {
    return null
  }
  const level = headingLevel(start)
  const out = doc.createElement('div')

  if (withHeading) {
    const heading = start.cloneNode(true)
    // -> The including page may have a heading with the same id; the anchor belongs to the source page
    heading.removeAttribute('id')
    out.append(heading)
  }
  for (let el = start.nextElementSibling; el; el = el.nextElementSibling) {
    const l = headingLevel(el)
    if (l && l <= level) {
      break
    }
    out.append(el.cloneNode(true))
  }
  return out.innerHTML
}
