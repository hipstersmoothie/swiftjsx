// Renders brand HTML to PNG with headless Chrome, with the site's Fredoka font inlined.
//   import { render } from './render.mjs'; await render(html, 'out.png', 1024, 1024)
import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
export const fredoka = readFileSync(join(here, 'fredoka.css'), 'utf8')

export const C = {
  bg: '#FDF6E9', ink: '#17141F', muted: '#5F596B', dot: 'rgba(23, 20, 31, .09)',
  pink: '#FF5C8A', orange: '#FF9F1C', yellow: '#FFD23F', teal: '#2EC4B6', blue: '#4C8DFF', purple: '#A78BFA', lime: '#B8E24A',
}

/** The site's four-point sparkle, centered at (cx, cy) with radius r. */
export function sparkle(cx, cy, r, { fill = C.yellow, stroke = C.ink, sw = r * 0.175 } = {}) {
  const k = r / 20
  const p = (x, y) => `${(cx + x * k).toFixed(2)} ${(cy + y * k).toFixed(2)}`
  const d = `M${p(0, -20)}C${p(2, -8)} ${p(8, -2)} ${p(20, 0)}C${p(8, 2)} ${p(2, 8)} ${p(0, 20)}C${p(-2, 8)} ${p(-8, 2)} ${p(-20, 0)}C${p(-8, -2)} ${p(-2, -8)} ${p(0, -20)}Z`
  return `<path d="${d}" fill="${fill}" stroke="${stroke}" stroke-width="${sw}" stroke-linejoin="round"/>`
}

export function page(body, w, h, extraCss = '') {
  return `<!doctype html><meta charset="utf-8"><style>${fredoka}
  html, body { margin: 0; width: ${w}px; height: ${h}px; overflow: hidden; }
  body { font-family: Fredoka, sans-serif; color: ${C.ink}; }
  ${extraCss}</style>${body}`
}

export function render(html, out, w, h) {
  const dir = mkdtempSync(join(tmpdir(), 'brand-'))
  const file = join(dir, 'page.html')
  writeFileSync(file, html)
  execFileSync(CHROME, [
    '--headless=new', '--disable-gpu', '--hide-scrollbars', '--force-device-scale-factor=1',
    `--window-size=${w},${h}`, '--virtual-time-budget=2000', `--screenshot=${resolve(out)}`, `file://${file}`,
  ], { stdio: 'ignore' })
  rmSync(dir, { recursive: true })
}
