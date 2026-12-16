// Ember Crypt's picture: a worklet that draws the game object each frame on
// a 160 × 192 pixel canvas.
import type { CanvasContext } from "swiftjsx";
import { C, PILLARS } from "./art";
import type { Game } from "./game";

function digits(n: number, width: number) {
  "worklet";
  let s = String(Math.floor(n));
  while (s.length < width) s = "0" + s;
  return s;
}

export function drawGame(ctx: CanvasContext, g: Game, w: number, h: number, time: number) {
  "worklet";
  const p = g.p;
  ctx.fillStyle = C.k;
  ctx.fillRect(0, 0, w, h);
  const sx = g.shake > 0.4 ? Math.round((Math.random() - 0.5) * g.shake) : 0;
  const sy = g.shake > 0.4 ? Math.round((Math.random() - 0.5) * g.shake) : 0;
  ctx.save();
  ctx.translate(sx, sy);
  ctx.drawTilemap("crypt", 0, 0);

  // Stains, then the braziers' warm pools of light.
  for (let i = 0; i < g.stains.length; i++) {
    const s = g.stains[i];
    // A rounded splat: a wide bar over a narrower, taller one.
    ctx.fillStyle = s.c;
    ctx.fillRect(s.x, s.y, s.w, s.h);
    if (s.w > 2) ctx.fillRect(s.x + 1, s.y - 1, s.w - 2, s.h + 2);
  }
  for (let i = 0; i < PILLARS.length; i++) {
    const [px, py] = PILLARS[i];
    const flick = 1 + Math.sin(time * 9 + i * 2) * 0.06 + Math.sin(time * 23 + i) * 0.04;
    const glow = ctx.createRadialGradient(px + 8, py + 8, 4, px + 8, py + 8, 34 * flick);
    glow.addColorStop(0, "#ff8a2a38");
    glow.addColorStop(1, "#ff8a2a00");
    ctx.fillStyle = glow;
    ctx.fillRect(px - 30, py - 30, 76, 76);
  }
  for (let i = 0; i < PILLARS.length; i++) {
    const [px, py] = PILLARS[i];
    ctx.drawSprite("flame", px + 4, py - 3, { frame: Math.floor(time * 10) + i });
  }

  // Spawn portals: a ring of sparks closing in.
  for (let i = 0; i < g.spawns.length; i++) {
    const s = g.spawns[i];
    const k = s.t / 0.8;
    const r = 2 + k * 9;
    for (let j = 0; j < 8; j++) {
      const a = (j / 8) * Math.PI * 2 + time * 5;
      ctx.fillStyle = j % 2 ? C.m : C.t;
      ctx.fillRect(Math.round(s.x + Math.cos(a) * r), Math.round(s.y + Math.sin(a) * r * 0.7), 1, 1);
    }
    if (Math.floor(time * 16) % 2) { ctx.fillStyle = C.q; ctx.fillRect(Math.round(s.x) - 2, Math.round(s.y), 5, 1); }
  }

  // Pickups bob and blink out.
  for (let i = 0; i < g.items.length; i++) {
    const it = g.items[i];
    if (it.life < 2.5 && Math.floor(time * 12) % 2) continue;
    const bob = Math.round(Math.sin(time * 5 + it.x) * 1.5);
    ctx.fillStyle = "#0b0a1290";
    ctx.fillRect(Math.round(it.x) - 3, Math.round(it.y) + 4, 7, 1);
    if (Math.floor(time * 4) % 4 === 0) {
      ctx.fillStyle = C.w;
      ctx.fillRect(Math.round(it.x) + 3, Math.round(it.y) - 5 + bob, 1, 1);
    }
    ctx.drawSprite(it.type, Math.round(it.x), Math.round(it.y) - 1 + bob, { anchor: [0.5, 0.5] });
  }

  // Shadows under everything that moves.
  ctx.fillStyle = "#0b0a12a0";
  for (let i = 0; i < g.foes.length; i++) {
    const e = g.foes[i];
    const r = Math.round(e.r);
    ctx.fillRect(Math.round(e.x) - r, Math.round(e.y) + r - 1, r * 2, 2);
  }
  if (!p.dead) ctx.fillRect(Math.round(p.x) - 3, Math.round(p.y) + 3, 6, 2);

  // Foes.
  for (let i = 0; i < g.foes.length; i++) {
    const e = g.foes[i];
    const x = Math.round(e.x), y = Math.round(e.y);
    const flipX = p.x < e.x;
    let name: string = e.type, frame = 0, z = 0, jx = 0;
    let white = e.flash > 0;
    if (e.type === "slime") {
      const air = e.t < 0.34;
      frame = air ? 0 : 1;
      z = air ? Math.round(Math.sin((e.t / 0.34) * Math.PI) * 4) : 0;
    } else if (e.type === "gazer") {
      frame = Math.floor(time * 6 + i) % 2;
      z = Math.round(Math.sin(time * 4 + i) * 1.5) + 2;
      if (e.state === 1 && Math.floor(time * 20) % 2) white = true;
    } else if (e.type === "brute") {
      frame = Math.floor(e.t * 3) % 2;
    } else if (e.type === "mite") {
      frame = Math.floor(time * 10 + i) % 2;
    } else if (e.type === "bat") {
      frame = Math.floor(time * (e.state === 2 ? 20 : 12) + i) % 2;
      z = 3;
      if (e.state === 1) { jx = Math.random() < 0.5 ? -1 : 1; if (Math.floor(time * 24) % 2) white = true; }
      if (e.state === 2) {
        ctx.drawSprite("bat", x - Math.round(e.vx * 0.04), y - z - Math.round(e.vy * 0.04), { frame, anchor: [0.5, 0.5], alpha: 0.25 });
        ctx.drawSprite("bat", x - Math.round(e.vx * 0.02), y - z - Math.round(e.vy * 0.02), { frame, anchor: [0.5, 0.5], alpha: 0.5 });
      }
    }
    if (white) name += "_w";
    ctx.drawSprite(name, x + jx, y - z, { frame, flipX, anchor: [0.5, 0.5] });
    if (e.type === "gazer" && !white) {
      // The pupil follows you.
      const dx = p.x - e.x, dy = p.y - e.y, d = Math.hypot(dx, dy) || 1;
      ctx.fillStyle = C.k;
      ctx.fillRect(x - 1 + Math.round((dx / d) * 1.4), y - z + Math.round((dy / d) * 1.2), 2, 2);
      if (e.state === 1) {
        ctx.fillStyle = Math.floor(time * 20) % 2 ? C.p : C.w;
        ctx.fillRect(x - 1 + Math.round((dx / d) * 5), y - z + Math.round((dy / d) * 5), 2, 2);
      }
    }
  }

  // The keeper, the lantern-wand, and the muzzle flash.
  if (!p.dead && !(p.inv > 0 && Math.floor(time * 18) % 2)) {
    const step = p.moving ? Math.floor(p.walk) % 2 : 0;
    const x = Math.round(p.x), y = Math.round(p.y) - step;
    ctx.drawSprite(p.inv > 1.35 ? "keeper_w" : "keeper", x, y, { frame: step, flipX: p.face < 0, anchor: [0.5, 0.6] });
    const gx = Math.round(p.x + p.ax * 5), gy = Math.round(p.y + p.ay * 4) - 1;
    ctx.fillStyle = C.o;
    ctx.fillRect(gx - 1, gy - 1, 2, 2);
    ctx.fillStyle = C.y;
    ctx.fillRect(gx - 1, gy - 1, 1, 1);
    if (p.muzzle > 0) {
      const mx = Math.round(p.x + p.ax * 8), my = Math.round(p.y + p.ay * 7) - 1;
      ctx.fillStyle = C.w;
      ctx.fillRect(mx - 1, my - 1, 3, 3);
      ctx.fillStyle = C.y;
      ctx.fillRect(mx - 2, my, 5, 1);
      ctx.fillRect(mx, my - 2, 1, 5);
    }
    if (p.spread > 0 || p.rapid > 0) {
      // A little orbit of power.
      const a = time * 8;
      ctx.fillStyle = p.spread > 0 ? C.c : C.y;
      ctx.fillRect(Math.round(p.x + Math.cos(a) * 7), Math.round(p.y + Math.sin(a) * 5), 1, 1);
      ctx.fillStyle = p.rapid > 0 ? C.y : C.c;
      ctx.fillRect(Math.round(p.x - Math.cos(a) * 7), Math.round(p.y - Math.sin(a) * 5), 1, 1);
    }
  }

  // Embers (yours) and orbs (theirs).
  for (let i = 0; i < g.bullets.length; i++) {
    const b = g.bullets[i];
    const x = Math.round(b.x), y = Math.round(b.y);
    ctx.fillStyle = C.R;
    ctx.fillRect(Math.round(b.x - b.vx * 0.02), Math.round(b.y - b.vy * 0.02), 1, 1);
    ctx.fillStyle = C.o;
    ctx.fillRect(Math.round(b.x - b.vx * 0.01), Math.round(b.y - b.vy * 0.01), 1, 1);
    ctx.fillStyle = C.y;
    ctx.fillRect(x, y, 2, 2);
  }
  for (let i = 0; i < g.shots.length; i++) {
    const s = g.shots[i];
    const x = Math.round(s.x), y = Math.round(s.y);
    const big = Math.floor(time * 12 + i) % 2;
    ctx.fillStyle = C.R;
    ctx.fillRect(x - 2 - big, y - 1, 5 + big * 2, 3);
    ctx.fillRect(x - 1, y - 2 - big, 3, 5 + big * 2);
    ctx.fillStyle = C.p;
    ctx.fillRect(x - 1, y - 1, 3, 3);
    ctx.fillStyle = C.w;
    ctx.fillRect(x, y, 1, 1);
  }

  // Debris.
  for (let i = 0; i < g.parts.length; i++) {
    const q = g.parts[i];
    ctx.fillStyle = q.c;
    const s = q.life < q.max * 0.35 ? 1 : q.s;
    ctx.fillRect(Math.round(q.x), Math.round(q.y), s, s);
  }

  // Score pop-ups.
  ctx.font = "8px pixel";
  ctx.textAlign = "center";
  ctx.textBaseline = "top";
  ctx.textOutline = C.k;
  ctx.textShadow = null;
  for (let i = 0; i < g.pops.length; i++) {
    const q = g.pops[i];
    if (q.big) continue;
    ctx.fillStyle = q.c;
    const half = q.text.length * 3 + 1;
    ctx.fillText(q.text, Math.round(Math.max(half + 1, Math.min(w - half - 1, q.x))), Math.round(q.y) - 4);
  }
  ctx.restore();

  // The lantern's light: the crypt is dark away from the keeper.
  const lx = p.dead ? 80 : p.x, ly = p.dead ? 100 : p.y;
  const dark = ctx.createRadialGradient(lx + sx, ly + sy, 16, lx + sx, ly + sy, 130);
  dark.addColorStop(0, "#0b0a1200");
  dark.addColorStop(0.5, "#0b0a1230");
  dark.addColorStop(1, "#0b0a1290");
  ctx.fillStyle = dark;
  ctx.fillRect(0, 14, w, h - 14);

  // Big call-outs (combo, power-ups), one at a time (not over the title).
  ctx.textAlign = "center";
  ctx.textBaseline = "top";
  for (let i = g.pops.length - 1; i >= 0; i--) {
    const q = g.pops[i];
    if (!q.big || g.attract) continue;
    const t = 1.1 - q.life;
    const grow = t < 0.12 ? 24 : 16;
    if (q.life < 0.3 && Math.floor(time * 20) % 2) break;
    ctx.font = grow + "px pixel";
    ctx.fillStyle = q.c;
    ctx.textOutline = C.k;
    ctx.fillText(q.text, 80, 26 - (t < 0.12 ? 4 : 0));
    break;
  }

  // Wave banner.
  if (g.bannerT > 0 && !g.attract) {
    const t = 2 - g.bannerT;
    const slide = t < 0.18 ? (0.18 - t) / 0.18 : g.bannerT < 0.25 ? -(0.25 - g.bannerT) / 0.25 : 0;
    const x = 80 + Math.round(slide * 170);
    ctx.fillStyle = "#0b0a12c8";
    ctx.fillRect(0, 82, w, g.sub ? 33 : 22);
    ctx.fillStyle = C.o;
    ctx.fillRect(0, 82, w, 1);
    ctx.fillRect(0, g.sub ? 114 : 103, w, 1);
    ctx.font = "16px pixel";
    ctx.textOutline = C.R;
    ctx.fillStyle = C.y;
    ctx.fillText(g.banner, x, 86);
    if (g.sub) {
      ctx.font = "8px pixel";
      ctx.textOutline = null;
      ctx.fillStyle = C.w;
      ctx.fillText(g.sub, x, 104);
    }
  }

  // Hit and nova flashes.
  if (g.flash > 0) {
    ctx.globalAlpha = Math.min(0.42, g.flash * 1.4);
    ctx.fillStyle = g.flashColor;
    ctx.fillRect(0, 0, w, h);
    ctx.globalAlpha = 1;
  }

  // HUD on the top wall: hearts, wave, combo, score (not in the demo).
  if (g.attract) return;
  ctx.fillStyle = "#0b0a12e0";
  ctx.fillRect(0, 0, w, 13);
  ctx.fillStyle = C.h;
  ctx.fillRect(0, 13, w, 1);
  const hearts = Math.max(3, p.hp);
  for (let i = 0; i < hearts; i++) {
    const beat = p.hp === 1 && i === 0 && Math.floor(time * 4) % 2 ? -1 : 0;
    ctx.drawSprite(i < p.hp ? "hp" : "hpEmpty", 3 + i * 7, 4 + beat);
  }
  ctx.font = "8px pixel";
  ctx.textBaseline = "top";
  ctx.textOutline = null;
  ctx.textShadow = C.R;
  ctx.textAlign = "right";
  ctx.fillStyle = C.y;
  ctx.fillText(digits(g.score, 6), 157, 3);
  ctx.textShadow = null;
  ctx.textAlign = "center";
  if (g.mult > 1) {
    const pulse = g.multT < 1 && Math.floor(time * 10) % 2;
    ctx.fillStyle = pulse ? C.R : C.o;
    ctx.fillText("×" + g.mult, 82, 3);
    ctx.fillStyle = C.h;
    ctx.fillRect(68, 11, 28, 1);
    ctx.fillStyle = C.o;
    ctx.fillRect(68, 11, Math.round(28 * Math.min(1, g.multT / 3.2)), 1);
  } else if (g.wave > 0) {
    ctx.fillStyle = C.t;
    ctx.fillText("WAVE " + g.wave, 82, 3);
  }

  // Power-up timers on the bottom wall.
  let px = 4;
  if (p.spread > 0) {
    ctx.drawSprite("trident", px, 185);
    ctx.fillStyle = C.c;
    ctx.fillRect(px + 9, 188, Math.ceil(p.spread * 2), 2);
    px += 40;
  }
  if (p.rapid > 0) {
    ctx.drawSprite("bolt", px, 185);
    ctx.fillStyle = C.y;
    ctx.fillRect(px + 9, 188, Math.ceil(p.rapid * 2), 2);
  }

  // Low health: the edges pulse red.
  if (p.hp === 1 && !p.dead && g.mode === "play") {
    const a = 0.25 + Math.sin(time * 6) * 0.2;
    ctx.globalAlpha = a;
    ctx.fillStyle = C.r;
    ctx.fillRect(0, 14, 2, h - 14); ctx.fillRect(w - 2, 14, 2, h - 14); ctx.fillRect(0, h - 2, w, 2);
    ctx.globalAlpha = 1;
  }
}
