import { LitElement, html } from 'lit'
import { unsafeHTML } from 'lit/directives/unsafe-html.js'

import { cutSection } from './section.js'

/*
  Block Include Section

  Like the built-in `block-include` (blocks/block-include/component.js in Wiki.js 3), which this is
  copied from, but draws one section of the other page instead of all of it: from the named heading
  to the next heading of the same or a higher level.

      ::block-include-section{path="manuals/dualshield/6/install" section="install-the-agent"}
      ::

  The page is fetched the way `block-include` fetches it, so its HTML is the render the server already
  sanitised, and what is drawn is a slice of that. Props are only compared with ids, never inserted.
*/

/** How many includes may nest before the chain is treated as a mistake. */
const MAX_DEPTH = 3

/** Both include blocks, so a loop through either kind is caught. */
const INCLUDE_TAGS = 'block-include, block-include-section'

function normalizePath(path) {
  return (path ?? '').trim().replace(/^\/+/, '').replace(/\/+$/, '').toLowerCase() || 'home'
}

function normalizeSection(section) {
  return (section ?? '').trim().replace(/^#/, '').toLowerCase()
}

export class BlockIncludeSectionElement extends LitElement {
  static definition = {
    block: 'include-section',
    version: '0.1.1',
    name: 'Include Section',
    description: 'Transclude one section of another page inside this one.',
    icon: 'duplicate',
    props: [
      {
        // -> 'string', not 'page' like block-include: Wiki.js releases before the page type reached
        //    packaged blocks refuse the whole package over it ("has no usable type")
        name: 'path',
        type: 'string',
        label: 'Page Path',
        hint: 'Path of the page to include from, without a leading slash.',
        required: true
      },
      {
        name: 'section',
        type: 'string',
        label: 'Section',
        hint: "The heading's anchor, as in the page's URL after #, or the heading's text.",
        required: true
      },
      {
        name: 'locale',
        type: 'string',
        label: 'Locale',
        hint: "Locale of the page to include from. This page's own locale when empty."
      },
      {
        name: 'showHeading',
        type: 'boolean',
        label: 'Show Heading',
        hint: "Draw the section's own heading above it."
      }
    ]
  }

  static get properties() {
    return {
      path: { type: String },
      section: { type: String },
      locale: { type: String },
      showHeading: { type: Boolean },

      // Internal Properties
      _loading: { state: true },
      _render: { state: true },
      _error: { state: true }
    }
  }

  // -> Light DOM, as block-include does: the section is page content and must be drawn by the page's
  //    own stylesheet, and nested blocks must be where the DOM walk below can find them
  createRenderRoot() {
    this.style.display = 'block'
    return this
  }

  constructor() {
    super()
    this._loading = true
    this._render = ''
    this._error = ''
    this.path = ''
    this.section = ''
    this.locale = ''
    this.showHeading = false
  }

  /**
   * Why this include would loop, or '' when it would not.
   *
   * A whole-page include above that names the same page already holds every section of it. A section
   * include above holds only its own section. The page being read is refused outright: which section
   * of it this element sits in is not known, and a link is the better tool for pointing elsewhere on
   * the same page.
   */
  _loopProblem(path, section) {
    if (normalizePath(WIKI_STATE.page.path) === path) {
      return 'A section of this same page cannot be included here. Link to it instead.'
    }
    let depth = 0
    let parent = this.parentElement?.closest(INCLUDE_TAGS)
    while (parent) {
      depth++
      const parentPath = normalizePath(parent.getAttribute('path'))
      const isSection = parent.tagName.toLowerCase() === 'block-include-section'
      if (
        parentPath === path &&
        (!isSection || normalizeSection(parent.getAttribute('section')) === section)
      ) {
        return `Including "${path}#${section}" here would loop: it is already open above.`
      }
      parent = parent.parentElement?.closest(INCLUDE_TAGS)
    }
    if (depth >= MAX_DEPTH) {
      return `Includes are nested more than ${MAX_DEPTH} pages deep.`
    }
    return ''
  }

  /** Fetch the components for any block the included section brought with it (as block-include). */
  async _loadNestedBlocks() {
    for (const el of this.querySelectorAll(':not(:defined)')) {
      const tag = el.tagName.toLowerCase()
      if (!tag.startsWith('block-')) {
        continue
      }
      try {
        await import(/* @vite-ignore */ `/_blocks/${tag}.js`)
      } catch (err) {
        console.warn(`Failed to load ${tag}: ${err.message}`)
      }
    }
  }

  async connectedCallback() {
    super.connectedCallback()

    const path = normalizePath(this.path)
    const section = normalizeSection(this.section)

    if (!section) {
      this._error = 'No section named. Set the Section to a heading anchor of the page.'
    } else {
      this._error = this._loopProblem(path, section)
    }

    if (!this._error) {
      try {
        const page = await API_CLIENT.get(`sites/${WIKI_STATE.site.id}/pages/include`, {
          searchParams: {
            path,
            locale: this.locale || WIKI_STATE.page.locale
          }
        }).json()
        if (page.isLocked) {
          this._error = `The page "${path}" is password protected. Open it to enter the password.`
        } else {
          const cut = cutSection(document, page.render ?? '', this.section, this.showHeading)
          if (cut === null) {
            this._error = `The page "${path}" has no section "${this.section}".`
          } else {
            this._render = cut
          }
        }
      } catch (err) {
        this._error =
          err.response?.status === 404
            ? `There is no page at "${path}".`
            : `The page "${path}" could not be included.`
      }
    }

    this._loading = false
    if (this._render) {
      await this.updateComplete
      await this._loadNestedBlocks()
    }
  }

  render() {
    if (this._loading) {
      return null
    }
    if (this._error) {
      return html`
        <div
          style="
            color: var(--q-negative, #c10015);
            border: 1px dashed color-mix(in srgb, currentColor 50%, transparent);
            border-radius: 5px;
            padding: 1rem;
            margin-bottom: 16px;
          ">
          ${this._error}
        </div>
      `
    }
    return html`${unsafeHTML(this._render)}`
  }
}

window.customElements.define('block-include-section', BlockIncludeSectionElement)
