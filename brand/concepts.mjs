// Logo directions for gadg.at, side by side: node brand/concepts.mjs → brand/out/concepts.png
import { mkdirSync } from 'node:fs'
import { pathToFileURL } from 'node:url'
import { C, sparkle, page, render } from './render.mjs'

const tile = (x, y, s, fill, { rx = s * 0.26, sw = 26, shadow = 18, dash } = {}) =>
  (shadow ? `<rect x="${x + shadow}" y="${y + shadow}" width="${s}" height="${s}" rx="${rx}" fill="${C.ink}"/>` : '') +
  `<rect x="${x}" y="${y}" width="${s}" height="${s}" rx="${rx}" fill="${fill}" stroke="${C.ink}" stroke-width="${sw}"${dash ? ` stroke-dasharray="${dash}" stroke-linecap="round"` : ''}/>`

export const icons = {
  // A: today's mark, the sparkle on pink.
  sparkle: () => `<rect width="1024" height="1024" fill="${C.pink}"/>${sparkle(512, 512, 330, { sw: 36 })}`,

  // B: three gadgets and a fourth being made.
  grid: () => {
    const s = 290, g = 64, o = (1024 - (2 * s + g)) / 2 - 9
    return `<rect width="1024" height="1024" fill="${C.pink}"/>` +
      tile(o, o, s, C.teal) + tile(o + s + g, o, s, C.yellow) + tile(o, o + s + g, s, C.purple) +
      tile(o + s + g, o + s + g, s, 'rgba(255,255,255,.18)', { shadow: 0, dash: '2 52', sw: 26 }) +
      sparkle(o + s + g + s / 2, o + s + g + s / 2, 92, { sw: 22 })
  },

  // C: a chunky g with a sparkle.
  g: () => `<rect width="1024" height="1024" fill="${C.pink}"/>
    <text x="536" y="640" text-anchor="middle" font-family="Fredoka" font-weight="700" font-size="780" fill="${C.ink}">g</text>
    <text x="512" y="616" text-anchor="middle" font-family="Fredoka" font-weight="700" font-size="780" fill="${C.yellow}" stroke="${C.ink}" stroke-width="30" paint-order="stroke" stroke-linejoin="round">g</text>
    ${sparkle(752, 268, 86, { sw: 22 })}`,

  // D: a little gadget with a sparkle on its antenna.
  gadget: () => `<rect width="1024" height="1024" fill="${C.pink}"/>
    <path d="M512 400V250" stroke="${C.ink}" stroke-width="30" stroke-linecap="round"/>
    <rect x="238" y="406" width="600" height="456" rx="140" fill="${C.ink}"/>
    <rect x="212" y="380" width="600" height="456" rx="140" fill="${C.yellow}" stroke="${C.ink}" stroke-width="32"/>
    <ellipse cx="402" cy="578" rx="38" ry="52" fill="${C.ink}"/><ellipse cx="622" cy="578" rx="38" ry="52" fill="${C.ink}"/>
    <ellipse cx="318" cy="680" rx="44" ry="28" fill="${C.pink}" opacity=".55"/><ellipse cx="706" cy="680" rx="44" ry="28" fill="${C.pink}" opacity=".55"/>
    <path d="M452 690q60 52 120 0" fill="none" stroke="${C.ink}" stroke-width="28" stroke-linecap="round"/>
    ${sparkle(512, 205, 92, { sw: 22 })}`,
}

export const svg = (name, size) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="${size}" height="${size}">${icons[name]()}</svg>`

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  mkdirSync('brand/out', { recursive: true })
  const names = Object.keys(icons)
  const col = (name, i) => `<div class="col">
    <div class="label">${'ABCD'[i]}</div>
    <div class="big">${svg(name, 300)}</div>
    <div class="row"><div class="small">${svg(name, 60)}</div><div class="small tiny">${svg(name, 29)}</div></div>
    <div class="lockup"><div class="mark">${svg(name, 64)}</div><span>gadg<b>.</b>at</span></div>
  </div>`
  const css = `body { background: ${C.bg}; background-image: radial-gradient(${C.dot} 1.5px, transparent 1.5px); background-size: 22px 22px;
      display: flex; gap: 40px; padding: 50px; box-sizing: border-box; }
    .col { width: 360px; display: flex; flex-direction: column; align-items: center; gap: 30px; }
    .label { font-weight: 700; font-size: 34px; }
    .big svg, .small svg, .mark svg { display: block; }
    .big, .small, .mark { border-radius: 22.5%; overflow: hidden; box-shadow: 8px 8px 0 ${C.ink}; outline: 5px solid ${C.ink}; }
    .small { box-shadow: 4px 4px 0 ${C.ink}; outline-width: 3px; } .tiny { box-shadow: 2px 2px 0 ${C.ink}; outline-width: 2px; }
    .row { display: flex; gap: 30px; align-items: center; }
    .lockup { display: flex; align-items: center; gap: 18px; font-weight: 600; font-size: 56px; letter-spacing: -.01em; }
    .lockup .mark { box-shadow: 4px 4px 0 ${C.ink}; outline-width: 4px; } .lockup b { color: ${C.pink}; }`
  render(page(names.map(col).join(''), 1700, 660, css), "brand/out/concepts.png", 1700, 660)
  for (const n of names) render(page(svg(n, 1024), 1024, 1024), `brand/out/icon-${n}.png`, 1024, 1024)
  console.log('brand/out/concepts.png')
}
