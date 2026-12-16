// gadg.at's brand assets, from the grid mark (three gadgets and a fourth being made; concepts.mjs B) and Fredoka:
//   node brand/build.mjs → brand/out/
//     logo-mark.svg / .png       the icon, square (1024)
//     logo-lockup.png            mark + wordmark, transparent (2400×720)
//     logo-lockup-on-cream.png   the same on the site's cream
//     avatar.png                 Bluesky avatar (1000, shown as a circle)
//     banner.png                 Bluesky banner (3000×1000; the avatar covers its bottom left)
import { mkdirSync, writeFileSync } from 'node:fs'
import { C, page, render } from './render.mjs'
import { icons } from './concepts.mjs'

mkdirSync('brand/out', { recursive: true })

const mark = (size) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="${size}" height="${size}">${icons.grid()}</svg>`
// The mark as a rounded tile with an ink outline, like the site's (for the lockup; the icon itself is square).
const tileMark = (size) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="-40 -40 1104 1104" width="${size}" height="${size}">
  <clipPath id="r"><rect width="1024" height="1024" rx="250"/></clipPath><g clip-path="url(#r)">${icons.grid()}</g>
  <rect width="1024" height="1024" rx="250" fill="none" stroke="${C.ink}" stroke-width="64"/></svg>`
const dots = `background: ${C.bg}; background-image: radial-gradient(${C.dot} 3px, transparent 3px); background-size: 44px 44px;`

writeFileSync('brand/out/logo-mark.svg', mark(1024) + '\n')
render(page(mark(1024), 1024, 1024), 'brand/out/logo-mark.png', 1024, 1024)
// Shown as a circle, so the grid gets more room around it.
const avatar = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1000" height="1000"><rect width="1024" height="1024" fill="${C.pink}"/>
  <g transform="translate(512 512) scale(.84) translate(-512 -512)">${icons.grid()}</g></svg>`
render(page(avatar, 1000, 1000), 'brand/out/avatar.png', 1000, 1000)

const lockup = (bg) => page(`<div class="l">${tileMark(440)}<span>gadg<b>.</b>at</span></div>`, 2400, 720, `
  body { ${bg} display: flex; align-items: center; justify-content: center; }
  .l { display: flex; align-items: center; gap: 70px; } .l svg { filter: drop-shadow(14px 14px 0 ${C.ink}); }
  span { font-weight: 600; font-size: 330px; letter-spacing: -.01em; line-height: 1; padding-bottom: 40px; } b { color: ${C.pink}; }`)
render(lockup('background: transparent;'), 'brand/out/logo-lockup.png', 2400, 720)
render(lockup(dots), 'brand/out/logo-lockup-on-cream.png', 2400, 720)

const tiles = [
  // Each shared with a few people (the faces on its corner).
  { e: '🎲', c: C.teal, x: 2250, y: 110, r: -8, f: ['🐻', '🦊', '🐸'] },
  { e: '🥁', c: C.yellow, x: 2640, y: 250, r: 7, f: ['🐼', '🐯'] },
  { e: '⏳', c: C.purple, x: 2190, y: 560, r: 6, f: ['🐨', '🐰'] },
  { e: '🧾', c: C.orange, x: 2590, y: 640, r: -6, f: ['🦁', '🐷', '🐶'] },
]
render(page(`
  <div class="head"><h1>Say it.<br>Your iPhone <mark>builds it.</mark></h1>
  <p>Make tiny apps by asking.<br><b>Share them with your people.</b></p></div>
  ${tiles.map((t) => `<div class="tile" style="left:${t.x}px;top:${t.y}px;background:${t.c};transform:rotate(${t.r}deg)">${t.e}<div class="faces">${t.f.map((f, i) => `<span style="background:${[C.bg, C.lime, C.blue][i]}">${f}</span>`).join('')}</div></div>`).join('')}`,
  3000, 1000, `
  body { ${dots} position: relative; }
  .head { position: absolute; left: 560px; top: 120px; }
  h1 { margin: 0; font-weight: 700; font-size: 168px; line-height: .98; letter-spacing: -.02em; }
  mark { background: ${C.yellow}; color: inherit; padding: 0 30px 10px; border: 10px solid ${C.ink}; border-radius: 40px;
    box-shadow: 13px 13px 0 ${C.ink}; display: inline-block; margin-top: 24px; }
  p { margin: 50px 0 0; font-weight: 500; font-size: 68px; line-height: 1.25; color: ${C.muted}; } p b { font-weight: 600; color: ${C.ink}; }
  .tile { position: absolute; width: 260px; height: 260px; border-radius: 66px; border: 12px solid ${C.ink}; box-sizing: border-box;
    box-shadow: 16px 16px 0 ${C.ink}; display: flex; align-items: center; justify-content: center; font-size: 130px; }
  .faces { position: absolute; right: -40px; bottom: -34px; display: flex; }
  .faces span { width: 96px; height: 96px; border-radius: 50%; border: 9px solid ${C.ink}; box-sizing: border-box; margin-left: -30px;
    display: flex; align-items: center; justify-content: center; font-size: 52px; }`),
  'brand/out/banner.png', 3000, 1000)
console.log('brand/out: logo-mark.svg/png, logo-lockup(-on-cream).png, avatar.png, banner.png')
