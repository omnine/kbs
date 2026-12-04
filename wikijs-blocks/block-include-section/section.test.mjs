// Tests for section.js. Run from this folder with jsdom available:
//   npm i --no-save jsdom && node --test section.test.mjs
import test from 'node:test'
import assert from 'node:assert/strict'
import { JSDOM } from 'jsdom'

import { cutSection, slugifyHeading } from './section.js'

const { document } = new JSDOM('').window

const PAGE = `
<p>Intro</p>
<h2 id="install-the-agent">Install the Agent</h2>
<p>Step one</p>
<h3 id="on-windows">On Windows</h3>
<p>Run setup.exe</p>
<div class="callout"><p>Note</p></div>
<h3 id="on-linux">On Linux</h3>
<p>Run setup.sh</p>
<h2 id="configure">Configure</h2>
<p>Settings</p>
<h1 id="appendix">Appendix</h1>
<p>Last</p>
`

const text = (html) => {
  const d = document.createElement('div')
  // -> Only elements are copied, not the whitespace between them, so space them out to read the text
  d.innerHTML = html.replaceAll('><', '> <')
  return d.textContent.replace(/\s+/g, ' ').trim()
}

test('h2 section runs to the next h2 and keeps its subsections', () => {
  assert.equal(
    text(cutSection(document, PAGE, 'install-the-agent')),
    'Step one On Windows Run setup.exe Note On Linux Run setup.sh'
  )
})

test('h3 section stops at the next h3', () => {
  assert.equal(text(cutSection(document, PAGE, 'on-windows')), 'Run setup.exe Note')
})

test('h3 section stops at a higher heading', () => {
  assert.equal(text(cutSection(document, PAGE, 'on-linux')), 'Run setup.sh')
})

test('last section runs to the end', () => {
  assert.equal(text(cutSection(document, PAGE, 'appendix')), 'Last')
})

test('accepts a leading # and heading text', () => {
  assert.equal(text(cutSection(document, PAGE, '#configure')), 'Settings')
  assert.equal(text(cutSection(document, PAGE, 'On Windows')), 'Run setup.exe Note')
})

test('heading is kept without its id when asked', () => {
  const out = cutSection(document, PAGE, 'configure', true)
  assert.match(out, /^<h2>Configure<\/h2>/)
  assert.doesNotMatch(out, /id="configure"/)
})

test('missing section and non-heading ids give null', () => {
  assert.equal(cutSection(document, PAGE, 'nope'), null)
  assert.equal(cutSection(document, '<div id="x"><p>a</p></div>', 'x'), null)
  assert.equal(cutSection(document, PAGE, ''), null)
})

test('a heading inside a container ends with the container', () => {
  const html = '<block-tabs><block-tab><h2 id="a">A</h2><p>in tab</p></block-tab></block-tabs><p>after</p>'
  assert.equal(text(cutSection(document, html, 'a')), 'in tab')
})

test('section text is matched as an id, never parsed as HTML', () => {
  assert.equal(cutSection(document, PAGE, '<img src=x onerror=alert(1)>'), null)
})

test('slugifyHeading matches the Wiki.js rule', () => {
  assert.equal(slugifyHeading('  Install the Agent (v6.2)! '), 'install-the-agent-v62')
  assert.equal(slugifyHeading('Über  --  Größe'), 'über-größe')
  assert.equal(slugifyHeading('!!!'), 'section')
})
