// Pulsar's picture: thin strokes of light on black, drawn additively
// ("lighter") in batches by color, each batch stroked three times (a wide
// faint halo, a mid glow, a hot thin core) under the Canvas's bloom.
import type { CanvasContext } from "swiftjsx";
import { COL, HOT, K_COLOR, K_SIZE, SHAPES, SHIP_SHAPE, C_SHIP, C_DART, C_RED, C_WHITE, type Game } from "./game";

// MARK: A stroke font, on a 4 × 6 grid: each glyph is polylines of (x, y) digit pairs.
const GLYPHS: Record<string, string> = {
  A: "0602204246 0444", B: "003041423303 334445360600", C: "401001051646", D: "00304244360600", E: "40000646 0333",
  F: "400006 0333", G: "401001051636454323", H: "0006 4046 0343", I: "0040 2026 0646", J: "4045361605",
  K: "0006 400346", L: "000646", M: "0600224046", N: "06004640", O: "103041453616050110",
  P: "0600404303", Q: "004044260600 2446", R: "060040430346", S: "40100102133344453606", T: "0040 2026",
  U: "00064640", V: "002640", W: "0006234640", X: "0046 4006", Y: "002340 2326", Z: "00400646",
  "0": "0040460600 0640", "1": "112026 1636", "2": "004043030646", "3": "00404606 1343", "4": "000343 4046",
  "5": "400003434606", "6": "400006464303", "7": "004016", "8": "0040460600 0343", "9": "430300404606",
  ":": "2122 2425", "!": "2024 2526", "-": "1333", ".": "2526", "+": "2125 0343", "/": "4006", "'": "2021",
};
/** Parsed once: glyph → polylines of grid points. */
export const FONT: Record<string, number[][]> = {};
for (const ch of Object.keys(GLYPHS)) {
  FONT[ch] = GLYPHS[ch].split(" ").map((line) => line.split("").map((d) => Number(d)));
}

/** Width of `text` at `size` (the cap height). */
export function textWidth(text: string, size: number) {
  "worklet";
  const u = size / 6;
  return text.length * u * 6.2 - u * 2.2;
}

/** Adds `text` to the current path; `y` is the top; align -1 left, 0 center, 1 right. */
export function vtext(ctx: CanvasContext, font: Record<string, number[][]>, text: string, x: number, y: number, size: number, align: number) {
  "worklet";
  const u = size / 6, adv = u * 6.2;
  const w = textWidth(text, size);
  let x0 = align === 0 ? x - w / 2 : align < 0 ? x : x - w;
  for (let i = 0; i < text.length; i++) {
    const lines = font[text[i]];
    if (lines) {
      for (const line of lines) {
        for (let j = 0; j < line.length; j += 2) {
          const px = x0 + line[j] * u, py = y + line[j + 1] * u;
          if (j === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py);
        }
      }
    }
    x0 += adv;
  }
}

/** Strokes the current path as light: halo, glow, hot core. */
export function glow(ctx: CanvasContext, c: number, width: number, alpha: number) {
  "worklet";
  ctx.globalAlpha = 0.12 * alpha;
  ctx.lineWidth = width * 5;
  ctx.stroke(COL[c]);
  ctx.globalAlpha = 0.4 * alpha;
  ctx.lineWidth = width * 2.2;
  ctx.stroke(COL[c]);
  ctx.globalAlpha = alpha;
  ctx.lineWidth = width;
  ctx.stroke(HOT[c]);
}

/** A closed outline (unit `pts`) at x, y, scaled by s, turned by rot. */
export function poly(ctx: CanvasContext, pts: number[], x: number, y: number, s: number, rot: number) {
  "worklet";
  const cs = Math.cos(rot) * s, sn = Math.sin(rot) * s;
  for (let i = 0; i < pts.length; i += 2) {
    const px = x + pts[i] * cs - pts[i + 1] * sn, py = y + pts[i] * sn + pts[i + 1] * cs;
    if (i === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py);
  }
  ctx.closePath();
}

// The background grid: rings × points around each ring (unit circle tables), and scratch space for the bent points.
const GRID_RINGS = 12, GRID_SEGS = 48;
const GRID_COS: number[] = [], GRID_SIN: number[] = [];
for (let j = 0; j < GRID_SEGS; j++) { GRID_COS.push(Math.cos((j / GRID_SEGS) * Math.PI * 2)); GRID_SIN.push(Math.sin((j / GRID_SEGS) * Math.PI * 2)); }
const GRID_X: number[] = new Array(GRID_RINGS * GRID_SEGS).fill(0), GRID_Y: number[] = new Array(GRID_RINGS * GRID_SEGS).fill(0);

export function drawGame(ctx: CanvasContext, g: Game, font: Record<string, number[][]>, size: { width: number; height: number }, time: number) {
  "worklet";
  const W = size.width, H = size.height;
  const cx = g.cx, cy = g.cy, R = g.R;
  const pulse = Math.exp(-g.beat * 5);
  const top = H > 840 ? 62 : 24;

  // Deep black with a faint indigo haze around the core.
  ctx.globalCompositeOperation = "source-over";
  ctx.globalAlpha = 1;
  ctx.fillStyle = "#020108";
  ctx.fillRect(0, 0, W, H);
  const haze = ctx.createRadialGradient(cx, cy, 0, cx, cy, H * 0.6);
  haze.addColorStop(0, "#14104a");
  haze.addColorStop(0.45, "#07051c");
  haze.addColorStop(1, "#020108");
  ctx.fillStyle = haze;
  ctx.fillRect(0, 0, W, H);

  ctx.save();
  if (g.shake > 0) ctx.translate((Math.random() - 0.5) * g.shake * 2, (Math.random() - 0.5) * g.shake * 2);
  ctx.globalCompositeOperation = "lighter";
  ctx.lineCap = "round";
  ctx.lineJoin = "round";

  // MARK: The polar grid, bent by every shock wave and the beat.
  // Ring points are computed once; the spokes go through every other one.
  const spin = time * 0.03, cs = Math.cos(spin), sn = Math.sin(spin);
  const gx = GRID_X, gy = GRID_Y;
  const warps = g.warps;
  for (let i = 0; i < GRID_RINGS; i++) {
    const r = 46 + i * 44;
    for (let j = 0; j < GRID_SEGS; j++) {
      const ux = GRID_COS[j] * cs - GRID_SIN[j] * sn, uy = GRID_SIN[j] * cs + GRID_COS[j] * sn;
      let x = cx + ux * r, y = cy + uy * r;
      for (let k = 0; k < warps.length; k++) {
        const w = warps[k];
        const dx = x - w.x, dy = y - w.y, d2 = dx * dx + dy * dy;
        const lo = w.r - 100, hi = w.r + 100;
        if (d2 > hi * hi || (lo > 0 && d2 < lo * lo)) continue;
        const d = Math.sqrt(d2) || 1, q = (d - w.r) / 34;
        const push = (w.amp * Math.exp(-q * q) * w.life) / w.max / d;
        x += dx * push; y += dy * push;
      }
      gx[i * GRID_SEGS + j] = x; gy[i * GRID_SEGS + j] = y;
    }
  }
  ctx.beginPath();
  for (let i = 0; i < GRID_RINGS; i++) {
    const o = i * GRID_SEGS;
    ctx.moveTo(gx[o], gy[o]);
    for (let j = 1; j < GRID_SEGS; j++) ctx.lineTo(gx[o + j], gy[o + j]);
    ctx.closePath();
  }
  for (let j = 0; j < GRID_SEGS; j += 2) {
    ctx.moveTo(gx[j], gy[j]);
    for (let i = 1; i < GRID_RINGS; i++) ctx.lineTo(gx[i * GRID_SEGS + j], gy[i * GRID_SEGS + j]);
  }
  ctx.globalAlpha = 0.3 + pulse * 0.18;
  ctx.lineWidth = 1.1;
  ctx.stroke("#4a4bff");

  // The beat's light ring, leaving the core.
  ctx.beginPath();
  ctx.circle(cx, cy, 30 + g.beat * 300);
  ctx.globalAlpha = 0.22 * (1 - g.beat);
  ctx.lineWidth = 2;
  ctx.stroke("#6a4bff");

  // The ship's orbit.
  ctx.beginPath();
  ctx.circle(cx, cy, R);
  ctx.setLineDash([3, 7]);
  glow(ctx, C_SHIP, 1, 0.35);
  ctx.setLineDash([]);

  // MARK: The core
  const breathe = 1 + pulse * 0.14;
  if (g.mode !== 2) {
    ctx.beginPath();
    poly(ctx, SHAPES[3], cx, cy, 22 * breathe, g.t * 0.7);
    glow(ctx, C_SHIP, 2, 1);
    ctx.beginPath();
    poly(ctx, [1, 0, -0.5, 0.866, -0.5, -0.866], cx, cy, 11 * breathe, -g.t * 1.6);
    poly(ctx, [1, 0, -0.5, 0.866, -0.5, -0.866], cx, cy, 11 * breathe, -g.t * 1.6 + Math.PI);
    glow(ctx, C_WHITE, 1.4, 0.9);
    // Shield segments.
    const seg = (Math.PI * 2) / 5;
    ctx.beginPath();
    for (let i = 0; i < g.shield; i++) {
      const a0 = -Math.PI / 2 + i * seg + 0.12, a1 = a0 + seg - 0.24;
      ctx.moveTo(cx + Math.cos(a0) * 36, cy + Math.sin(a0) * 36);
      ctx.arc(cx, cy, 36, a0, a1);
    }
    glow(ctx, C_SHIP, 2, 0.9);
    if (g.shield < 5) {
      ctx.beginPath();
      for (let i = Math.max(0, g.shield); i < 5; i++) {
        const a0 = -Math.PI / 2 + i * seg + 0.12, a1 = a0 + seg - 0.24;
        ctx.moveTo(cx + Math.cos(a0) * 36, cy + Math.sin(a0) * 36);
        ctx.arc(cx, cy, 36, a0, a1);
      }
      glow(ctx, C_RED, 1, 0.25 + (g.shield === 1 ? 0.25 * Math.sin(time * 12) : 0));
    }
    // The nova charge.
    if (g.nova > 0.001) {
      ctx.beginPath();
      if (g.nova >= 1) {
        ctx.circle(cx, cy, 46 + Math.sin(time * 8) * 1.5);
        glow(ctx, C_DART, 2, 0.75 + 0.25 * Math.sin(time * 8));
      } else {
        ctx.moveTo(cx, cy - 46);
        ctx.arc(cx, cy, 46, -Math.PI / 2, -Math.PI / 2 + g.nova * Math.PI * 2);
        glow(ctx, C_DART, 1.5, 0.7);
      }
    }
  }

  // MARK: Particles (line fragments and sparks), batched by color.
  for (let c = 0; c < COL.length; c++) {
    let any = false;
    ctx.beginPath();
    for (const q of g.pa) {
      if (q.c !== c) continue;
      any = true;
      const k = q.life / q.max;
      if (q.spark) {
        ctx.moveTo(q.x, q.y);
        ctx.lineTo(q.x - q.vx * 0.035, q.y - q.vy * 0.035);
      } else {
        const half = (q.len * (0.35 + 0.65 * k)) / 2;
        const ux = Math.cos(q.ang) * half, uy = Math.sin(q.ang) * half;
        ctx.moveTo(q.x - ux, q.y - uy);
        ctx.lineTo(q.x + ux, q.y + uy);
      }
    }
    if (any) glow(ctx, c, 1.5, 0.95);
  }

  // Shock rings.
  for (const r of g.rings) {
    ctx.beginPath();
    ctx.circle(r.x, r.y, r.r);
    glow(ctx, r.c, r.w, (r.life / r.max) * 0.8);
  }
  if (g.novaOn) {
    ctx.beginPath();
    ctx.circle(cx, cy, g.novaR);
    glow(ctx, C_DART, 5, 1);
    ctx.beginPath();
    ctx.circle(cx, cy, g.novaR * 0.93);
    glow(ctx, C_WHITE, 2, 0.6);
  }

  // MARK: Bolts and pellets
  if (g.bo.length) {
    ctx.beginPath();
    for (const b of g.bo) {
      ctx.moveTo(b.x, b.y);
      ctx.lineTo(b.x - b.vx * 0.024, b.y - b.vy * 0.024);
    }
    glow(ctx, C_SHIP, 2, 1);
  }
  if (g.pe.length) {
    ctx.beginPath();
    for (const q of g.pe) {
      poly(ctx, [1, 0, 0, 1, -1, 0, 0, -1], q.x, q.y, 6, q.rot);
      ctx.moveTo(q.x + 2, q.y);
      ctx.circle(q.x, q.y, 2);
    }
    glow(ctx, C_RED, 1.6, 1);
  }

  // MARK: Enemies, by color (hit flashes white).
  const edge = 14;
  for (let pass = 0; pass < 6; pass++) {
    const c = pass === 5 ? C_WHITE : [C_DART, 2, 3, 4, 5][pass];
    let any = false;
    ctx.beginPath();
    for (const e of g.en) {
      const ec = e.hit > 0 ? C_WHITE : K_COLOR[e.k];
      if (ec !== c) continue;
      any = true;
      const s = K_SIZE[e.k];
      const dartLike = e.k === 0 || e.k === 5;
      const rot = dartLike ? e.a + Math.PI : e.k === 2 ? e.a + Math.PI + Math.cos(e.ph) * 0.5 : e.rot;
      if (e.spawn > 0) {
        // Warping in: the outline condenses out of a big spinning ghost.
        const k = Math.min(1, e.spawn / 0.8);
        poly(ctx, SHAPES[e.k], e.x, e.y, s * (1 + k * 2.6), rot + k * 4);
        continue;
      }
      // Off screen: a chevron on the edge points the way in.
      if (e.x < -s || e.x > W + s || e.y < top - 10 || e.y > H + s) {
        const ix = Math.max(edge, Math.min(W - edge, e.x)), iy = Math.max(top + 6, Math.min(H - edge, e.y));
        poly(ctx, [1, 0, -0.6, 0.8, -0.6, -0.8], ix, iy, 7, Math.atan2(cy - e.y, cx - e.x));
        continue;
      }
      poly(ctx, SHAPES[e.k], e.x, e.y, s, rot);
      if (e.k === 3) poly(ctx, SHAPES[3], e.x, e.y, s * 0.48, -rot * 1.7);
      if (e.k === 4) { ctx.moveTo(e.x + 5, e.y); ctx.circle(e.x, e.y, 5); }
      if (e.k === 1) poly(ctx, SHAPES[1], e.x, e.y, s * 0.45, -rot);
      if (dartLike) {
        // A short exhaust streak behind it.
        const bx = Math.cos(e.a), by = Math.sin(e.a);
        ctx.moveTo(e.x + bx * s * 0.5, e.y + by * s * 0.5);
        ctx.lineTo(e.x + bx * s * 1.9, e.y + by * s * 1.9);
      }
    }
    if (any) glow(ctx, c, 1.8, 1);
  }

  // MARK: The ship and its light trail.
  if (g.alive) {
    const tr = g.trail;
    for (let seg = 0; seg < 3; seg++) {
      const from = seg * 5, to = Math.min(tr.length - 1, from + 5);
      if (to <= from) break;
      ctx.beginPath();
      for (let i = from; i <= to; i++) {
        const x = cx + Math.cos(tr[i]) * R, y = cy + Math.sin(tr[i]) * R;
        if (i === from) ctx.moveTo(x, y); else ctx.lineTo(x, y);
      }
      glow(ctx, C_SHIP, 3 - seg, 0.7 - seg * 0.22);
    }
    const blink = g.inv > 0 && Math.floor(time * 16) % 2 === 0;
    if (!blink) {
      const sx = cx + Math.cos(g.sa) * R, sy = cy + Math.sin(g.sa) * R;
      ctx.beginPath();
      poly(ctx, SHIP_SHAPE, sx, sy, 13, g.sa);
      glow(ctx, C_SHIP, 1.6, 1);
      // Aim sight.
      ctx.beginPath();
      ctx.moveTo(sx + Math.cos(g.sa) * 22, sy + Math.sin(g.sa) * 22);
      ctx.lineTo(sx + Math.cos(g.sa) * 120, sy + Math.sin(g.sa) * 120);
      ctx.setLineDash([2, 9]);
      ctx.globalAlpha = 0.35;
      ctx.lineWidth = 1;
      ctx.stroke(COL[C_SHIP]);
      ctx.setLineDash([]);
    }
  }

  // Score pop-ups.
  for (const q of g.pops) {
    const k = q.life / q.max;
    ctx.beginPath();
    const grow = k > 0.85 ? 1 + (k - 0.85) * 3 : 1;
    vtext(ctx, font, q.text, q.x, q.y - q.size * grow * 0.5, q.size * grow, 0);
    glow(ctx, q.c, q.size > 20 ? 2 : 1.2, Math.min(1, k * 2.2));
  }
  ctx.restore();

  ctx.globalCompositeOperation = "lighter";
  ctx.lineCap = "round";
  ctx.lineJoin = "round";

  // MARK: HUD
  if (g.mode === 1 || g.mode === 2) {
    ctx.beginPath();
    vtext(ctx, font, "SCORE", 22, top, 8, -1);
    glow(ctx, C_SHIP, 1, 0.55);
    ctx.beginPath();
    vtext(ctx, font, String(g.shown), 22, top + 14, 24, -1);
    glow(ctx, C_WHITE, 1.8, 1);
    ctx.beginPath();
    vtext(ctx, font, "WAVE", W / 2, top, 8, 0);
    glow(ctx, C_SHIP, 1, 0.55);
    ctx.beginPath();
    vtext(ctx, font, String(Math.max(1, g.wave)), W / 2, top + 14, 24, 0);
    glow(ctx, C_SHIP, 1.8, 1);
    if (g.mult > 1 || g.combo >= 2) {
      const bump = 1 + Math.max(0, g.comboT - 2.1) * 1.2;
      let x = 22;
      if (g.mult > 1) {
        ctx.beginPath();
        vtext(ctx, font, "X" + g.mult, 22, top + 50, 20 * bump, -1);
        glow(ctx, C_DART, 1.8, 1);
        x += textWidth("X" + g.mult, 20) + 10;
      }
      ctx.beginPath();
      vtext(ctx, font, g.combo + " CHAIN", x, top + (g.mult > 1 ? 58 : 52), g.mult > 1 ? 9 : 11, -1);
      glow(ctx, C_DART, 1, 0.8);
      ctx.beginPath();
      ctx.moveTo(22, top + 78);
      ctx.lineTo(22 + 120 * Math.max(0, g.comboT / 2.4), top + 78);
      glow(ctx, C_DART, 2, 0.9);
    }
    if (g.nova >= 1 && g.mode === 1) {
      ctx.beginPath();
      vtext(ctx, font, "NOVA READY", cx, cy + 62, 10, 0);
      glow(ctx, C_DART, 1.2, 0.6 + 0.4 * Math.sin(time * 8));
    }
  }

  // Big announcements.
  if ((g.bannerT > 0 || g.mode === 2) && g.banner && g.mode !== 0) {
    const life = g.bannerT;
    const inK = g.mode === 2 ? Math.min(1, g.overT * 5) : Math.min(1, (g.bannerMax - life) * 5);
    const scale = 1 + (1 - inK) * 0.6;
    const alpha = g.mode === 2 ? inK : Math.min(1, life * 2.5) * inK;
    const size = (g.banner.length > 8 ? 32 : 40) * scale;
    const by = g.mode === 2 ? cy - 30 : cy - R - 72;
    ctx.beginPath();
    vtext(ctx, font, g.banner, cx, by - size / 2, size, 0);
    glow(ctx, g.bannerC, 2.6, alpha);
    if (g.bannerSub) {
      ctx.beginPath();
      vtext(ctx, font, g.bannerSub, cx, by + size / 2 + 12, 11, 0);
      glow(ctx, C_WHITE, 1.2, alpha * 0.85);
    }
  }

  // MARK: Title (attract mode plays behind it).
  if (g.mode === 0) {
    const word = "PULSAR";
    const size = 64;
    const ty = Math.max(top + 62, cy - 300);
    const u = size / 6, adv = u * 6.2;
    let x0 = cx - textWidth(word, size) / 2;
    for (let i = 0; i < word.length; i++) {
      const flick = 0.82 + 0.18 * Math.sin(time * 9 + i * 1.7) * Math.sin(time * 2.3 + i);
      const lift = Math.sin(time * 2 + i * 0.6) * 2 + pulse * -3;
      ctx.beginPath();
      vtext(ctx, font, word[i], x0, ty + lift, size, -1);
      glow(ctx, i % 2 === 0 ? C_SHIP : C_DART, 3, flick);
      x0 += adv;
    }
    ctx.beginPath();
    const lw = textWidth(word, size) / 2;
    ctx.moveTo(cx - lw, ty + size + 16);
    ctx.lineTo(cx + lw, ty + size + 16);
    glow(ctx, C_DART, 1.5, 0.7);
    ctx.beginPath();
    vtext(ctx, font, "DEFEND THE CORE", cx, ty + size + 28, 11, 0);
    glow(ctx, C_WHITE, 1.2, 0.85);
  }

  // Full-screen flash.
  if (g.flash > 0) {
    ctx.globalAlpha = g.flash * 0.32;
    ctx.fillStyle = COL[g.flashC];
    ctx.fillRect(0, 0, W, H);
  }

  // Vector-monitor vignette.
  ctx.globalCompositeOperation = "source-over";
  ctx.globalAlpha = 1;
  const vig = ctx.createRadialGradient(cx, H / 2, H * 0.28, cx, H / 2, H * 0.72);
  vig.addColorStop(0, "#00000000");
  vig.addColorStop(1, "#000000b0");
  ctx.fillStyle = vig;
  ctx.fillRect(0, 0, W, H);
}
