// Sproutling's picture: skies with parallax, the stage, everyone in it, the
// HUD, and the cards (title, stage intro, clear, game over). Worklets: the
// Canvas `draw` calls `drawGame` every frame.
import type { CanvasContext, ColorValue } from "swiftjsx";
import { STAGES } from "./levels";
import {
  VW, VH, INTRO, PLAY, DYING, CLEAR, OVER, WIN,
  SEED, HEART, SPRING, STAKE, BLOOM, BEETLE, THISTLE, MOTH, type Game,
} from "./game";

const INK: ColorValue = "#17111f";
const PARTY: ColorValue[] = ["#ffd447", "#f59cbf", "#a9e060", "#86cdf2"];

/** Text in the pixel font, a character at a time (each glyph is drawn once and reused). */
function text(ctx: CanvasContext, s: string, x: number, y: number, color: ColorValue, align: number, size: number): void {
  "worklet";
  const adv = 6 * (size / 8);
  const w = s.length * adv - size / 8;
  let cx = Math.round(x - w * align);
  ctx.font = size + "px pixel";
  ctx.fillStyle = color;
  ctx.textAlign = "left";
  ctx.textBaseline = "top";
  for (let i = 0; i < s.length; i++) {
    const ch = s[i];
    if (ch !== " ") ctx.fillText(ch, cx, Math.round(y));
    cx += adv;
  }
}

function pad6(n: number): string {
  "worklet";
  const s = String(Math.floor(n));
  return "000000".slice(s.length) + s;
}

// MARK: Skies

function sky(ctx: CanvasContext, g: Game, time: number): void {
  "worklet";
  const cx = g.camX, th = g.theme;
  const bands: ColorValue[] = th === 0 ? ["#5aa8e6", "#6cb8ec", "#7fc6f0", "#95d3f3", "#acdff6", "#c6ebf8"]
    : th === 1 ? ["#0d0a1b", "#110c22", "#150f29", "#191330", "#1d1637", "#21193e"]
    : ["#2e2547", "#55305e", "#86406a", "#bd5468", "#e8775f", "#f9a65e"];
  const bh = 22;
  for (let i = 0; i < bands.length; i++) {
    ctx.fillStyle = bands[i];
    ctx.fillRect(0, i * bh, VW, i === bands.length - 1 ? VH : bh);
  }
  if (th === 0) {
    // Far lilac hills, clouds, then near green hills.
    hills(ctx, cx * 0.12, 166, 46, 120, "#a5b6e3", 0);
    for (let i = 0; i < 5; i++) {
      const p = 260;
      const x = ((i * 97 - cx * 0.25 - time * 4) % p + p) % p - 40;
      ctx.drawSprite("cloud", Math.round(x), 18 + ((i * 37) % 50), {});
    }
    hills(ctx, cx * 0.3, 176, 30, 80, "#79c06a", 1);
    hills(ctx, cx * 0.45, 184, 22, 60, "#4fae55", 2);
  } else if (th === 1) {
    // Crystal glints and hanging rock far back.
    for (let i = 0; i < 26; i++) {
      const p = 220;
      const x = ((i * 53 - cx * 0.2) % p + p) % p - 20;
      const y = 30 + ((i * 71) % 136);
      const tw = 0.5 + 0.5 * Math.sin(time * 2 + i * 1.7);
      ctx.fillStyle = i % 3 === 0 ? "#86cdf2" : i % 3 === 1 ? "#8b79b9" : "#f59cbf";
      ctx.globalAlpha = 0.25 + tw * 0.6;
      ctx.fillRect(Math.round(x), y, 1, 1);
      if (tw > 0.85) { ctx.fillRect(Math.round(x) - 1, y, 3, 1); ctx.fillRect(Math.round(x), y - 1, 1, 3); }
    }
    ctx.globalAlpha = 1;
    stalactites(ctx, cx * 0.25, "#2a2150", 26, 84);
    stalactites(ctx, cx * 0.4, "#3a2e68", 18, 60);
    hills(ctx, cx * 0.2, 196, 34, 90, "#261d4a", 3);
    hills(ctx, cx * 0.35, 200, 24, 64, "#33295f", 5);
  } else {
    // A low sun, far mountains, tree silhouettes.
    const sx = 108 - cx * 0.04;
    ctx.fillStyle = "#ffd98a";
    ctx.beginPath();
    ctx.circle(Math.round(sx), 128, 26);
    ctx.fill();
    ctx.fillStyle = "#fff0b8";
    ctx.beginPath();
    ctx.circle(Math.round(sx), 128, 20);
    ctx.fill();
    // Stripes across the sun (an 8-bit sunset).
    ctx.fillStyle = "#f9a65e";
    for (let i = 0; i < 4; i++) ctx.fillRect(Math.round(sx) - 30, 132 + i * 5, 60, 1 + i);
    hills(ctx, cx * 0.12, 176, 40, 110, "#a24f74", 4);
    trees(ctx, cx * 0.22, "#b4577a", 160, 0.75);
    trees(ctx, cx * 0.4, "#8a3f6e", 178, 0.95);
  }
}

/** Rolling hills: a row of big circles, repeating every `period`, scrolled by `off`. */
function hills(ctx: CanvasContext, off: number, base: number, r: number, period: number, color: ColorValue, seed: number): void {
  "worklet";
  ctx.fillStyle = color;
  const start = -((off % period) + period) % period - period;
  ctx.beginPath();
  for (let x = start; x < VW + period; x += period / 2) {
    const k = Math.floor((x + off) / (period / 2));
    const rr = r * (0.7 + 0.3 * Math.abs(Math.sin(k * 1.9 + seed)));
    ctx.circle(Math.round(x), base, Math.round(rr));
  }
  ctx.fill();
  ctx.fillRect(0, base, VW, VH - base);
}

function stalactites(ctx: CanvasContext, off: number, color: ColorValue, w: number, h: number): void {
  "worklet";
  ctx.fillStyle = color;
  const period = 60;
  const start = -((off % period) + period) % period - period;
  ctx.beginPath();
  for (let x = start; x < VW + period; x += period / 3) {
    const k = Math.floor((x + off) / (period / 3));
    const hh = h * (0.4 + 0.6 * Math.abs(Math.sin(k * 2.3)));
    ctx.moveTo(Math.round(x), 0);
    ctx.lineTo(Math.round(x + w / 2), Math.round(hh));
    ctx.lineTo(Math.round(x + w), 0);
  }
  ctx.fill();
}

function trees(ctx: CanvasContext, off: number, color: ColorValue, base: number, k: number): void {
  "worklet";
  ctx.fillStyle = color;
  const period = 70;
  const start = -((off % period) + period) % period - period;
  ctx.beginPath();
  for (let x = start; x < VW + period; x += period / 2) {
    const n = Math.floor((x + off) / (period / 2));
    const h = (24 + 14 * Math.abs(Math.sin(n * 1.3))) * k;
    const tx = Math.round(x);
    ctx.rect(tx - 2, base - h, 3, VH);
    ctx.circle(tx, Math.round(base - h), Math.round((9 + Math.abs(n % 3) * 2) * k));
    ctx.circle(tx - Math.round(7 * k), Math.round(base - h + 6 * k), Math.round(7 * k));
    ctx.circle(tx + Math.round(7 * k), Math.round(base - h + 5 * k), Math.round(8 * k));
  }
  ctx.fill();
  ctx.fillRect(0, base + 4, VW, VH);
}

// MARK: The world

function world(ctx: CanvasContext, g: Game, time: number): void {
  "worklet";
  const sh = g.shake > 0 ? g.shake : 0;
  const ox = Math.round(-g.camX + (sh > 0 ? (Math.random() * 2 - 1) * sh : 0));
  const oy = Math.round(-g.camY + (sh > 0 ? (Math.random() * 2 - 1) * sh : 0));
  // Pits fade to dark so a gap never reads as more grass.
  const bottom = g.rows[g.nrows - 1];
  const lip: ColorValue = g.theme === 1 ? "#140f26" : g.theme === 2 ? "#5a2a52" : "#2b6a48";
  const deep: ColorValue = g.theme === 1 ? "#08060f" : g.theme === 2 ? "#2a1430" : "#15302a";
  const c0 = Math.max(0, Math.floor(g.camX / 8) - 1);
  for (let c = c0; c < Math.min(g.cols, c0 + 21); c++) {
    const ch = bottom[c];
    if (ch === "#" || ch === "=" || ch === "X") continue;
    const px = c * 8 + ox, py = (g.nrows - 3) * 8 + oy;
    ctx.fillStyle = lip;
    ctx.fillRect(px, py + 3, 8, 5);
    ctx.fillStyle = deep;
    ctx.fillRect(px, py + 8, 8, 24);
  }
  ctx.drawTilemap("L" + g.stage, ox, oy);

  // Hints painted in the sky (the first stage teaches the moves).
  ctx.textOutline = INK;
  for (const h of STAGES[g.stage].hints) {
    const hx = h.col * 8 + ox, hy = h.row * 8 + oy;
    if (hx < -80 || hx > VW + 10) continue;
    const lines = h.text.split("\n");
    for (let i = 0; i < lines.length; i++) text(ctx, lines[i], hx, hy + i * 9, i === 0 ? "#fff3d6" : "#ffd447", 0, 8);
  }
  ctx.textOutline = null;

  for (const e of g.ents) {
    if (!e.on) continue;
    const x = Math.round(e.x + ox), y = Math.round(e.y + oy);
    if (x < -24 || x > VW + 8) continue;
    if (e.k === SEED) {
      const bob = Math.round(Math.sin(time * 3 + e.bx * 0.05) * 1.2);
      ctx.drawSprite("seed", x, y + bob, { frame: Math.floor(time * 7 + e.bx * 0.03) });
    } else if (e.k === HEART) {
      ctx.drawSprite("heart", x, y + Math.round(Math.sin(time * 4) * 1.5), { frame: Math.floor(time * 3) });
    } else if (e.k === SPRING) {
      ctx.drawSprite("spring", x, y - 2, { frame: e.st > 0 ? 1 : 0 });
    } else if (e.k === STAKE) {
      ctx.drawSprite("stake", x, y, { frame: e.st === 0 ? 0 : 1 + (Math.floor(time * 4) % 2) });
    } else if (e.k === BLOOM) {
      const f = e.st === 0 ? 0 : e.t < 0.25 ? 1 : 2;
      const sw = e.st === 0 ? Math.sin(time * 2) : 0;
      if (e.st === 1 && e.t < 0.6) {
        // A burst of light behind it as it opens.
        ctx.globalAlpha = 0.35 * (1 - e.t / 0.6);
        ctx.fillStyle = "#fff3d6";
        ctx.beginPath();
        ctx.circle(x + 8, y + 6, 10 + e.t * 50);
        ctx.fill();
        ctx.globalAlpha = 1;
      }
      ctx.drawSprite("bloom", x + Math.round(sw * 0.6), y, { frame: f });
    } else if (e.k === BEETLE || e.k === THISTLE) {
      const name = e.k === BEETLE ? "beetle" : "thistle";
      const f = e.st === 1 ? 2 : Math.floor(e.t * (e.k === BEETLE ? 6 : 5)) % 2;
      const dy = e.k === BEETLE ? -1 : 0;
      ctx.drawSprite(name, x, y + dy, { frame: f, flipX: e.dir > 0 && e.st !== 2, flipY: e.st === 2 });
    } else if (e.k === MOTH) {
      ctx.drawSprite("moth", x, y, { frame: Math.floor(e.t * 10) % 2, flipY: e.st === 2 });
    }
  }

  // Pip, squashed and stretched around the feet.
  const blink = g.inv > 0 && Math.floor(g.t * 20) % 2 === 0;
  if (!blink && g.hy < g.H + 30) {
    let f = 0;
    if (g.phase === DYING) f = 7;
    else if (g.phase === CLEAR && g.hvy !== 0) f = 5;
    else if (!g.ground) f = g.hvy < 0 ? 5 : 6;
    else if (Math.abs(g.hvx) > 12) f = [2, 3, 4, 3][Math.floor(g.runT * 11) % 4];
    else f = (time % 3.1) < 0.14 ? 1 : 0;
    const fx = Math.round(g.hx + g.hw / 2 + ox), fy = Math.round(g.hy + g.hh + oy);
    ctx.save();
    ctx.translate(fx, fy);
    ctx.scale(g.sx, g.sy);
    ctx.drawSprite("pip", 0, 1, { frame: f, flipX: g.face < 0, anchor: [0.5, 1] });
    ctx.restore();
  }

  // Sparks and debris.
  for (const p of g.parts) {
    ctx.globalAlpha = p.life / p.max < 0.3 ? 0.5 : 1;
    ctx.fillStyle = p.c;
    const s = p.life / p.max > 0.6 && p.s === 1 ? 2 : p.s;
    ctx.fillRect(Math.round(p.x + ox), Math.round(p.y + oy), s, s);
  }
  ctx.globalAlpha = 1;
  ctx.textOutline = INK;
  for (const p of g.pops) {
    if (p.t > 0.85 && Math.floor(p.t * 20) % 2 === 0) continue;
    text(ctx, p.text, p.x + ox + 4, p.y + oy, p.c, 0.5, 8);
  }
  ctx.textOutline = null;
}

// MARK: HUD and cards

function hud(ctx: CanvasContext, g: Game): void {
  "worklet";
  ctx.fillStyle = INK;
  ctx.globalAlpha = 0.55;
  ctx.fillRect(0, 0, VW, 11);
  ctx.globalAlpha = 1;
  ctx.textOutline = null;
  ctx.drawSprite("heart", 3, 2, { frame: 0 });
  text(ctx, "×" + Math.max(0, g.lives), 12, 2, "#fff3d6", 0, 8);
  ctx.drawSprite("seed", 29, 1, { frame: 0, scale: 1 });
  text(ctx, "×" + g.seeds, 37, 2, "#ffd447", 0, 8);
  text(ctx, pad6(g.score), 85, 2, "#fff3d6", 0.5, 8);
  // A little clock and the time left (red when it's short).
  const tl = Math.ceil(g.time);
  const low = tl <= 20 && g.phase === PLAY;
  const c = low && Math.floor(g.t * 4) % 2 === 0 ? "#d8433d" : "#fff3d6";
  ctx.fillStyle = c;
  ctx.fillRect(113, 3, 3, 1); ctx.fillRect(112, 4, 1, 3); ctx.fillRect(116, 4, 1, 3); ctx.fillRect(113, 7, 3, 1);
  ctx.fillRect(114, 4, 1, 2); ctx.fillRect(115, 5, 1, 1);
  text(ctx, String(tl), 141, 2, c, 1, 8);
}

/** The diamond curtain between scenes: `amount` 0 open … 1 closed. */
function curtain(ctx: CanvasContext, amount: number): void {
  "worklet";
  if (amount <= 0) return;
  ctx.fillStyle = INK;
  if (amount >= 1) { ctx.fillRect(0, 0, VW, VH); return; }
  ctx.beginPath();
  for (let y = 0; y <= VH + 16; y += 16) {
    for (let x = 0; x <= VW + 16; x += 16) {
      const k = Math.max(0, Math.min(1, amount * 1.7 - (x / VW) * 0.7));
      const r = Math.round(k * 12);
      if (r <= 0) continue;
      ctx.moveTo(x, y - r); ctx.lineTo(x + r, y); ctx.lineTo(x, y + r); ctx.lineTo(x - r, y); ctx.closePath();
    }
  }
  ctx.fill();
}

function card(ctx: CanvasContext, g: Game, time: number): void {
  "worklet";
  ctx.fillStyle = INK;
  ctx.fillRect(0, 0, VW, VH);
  const stage = STAGES[g.stage];
  ctx.textOutline = null;
  text(ctx, "STAGE " + (g.stage + 1), VW / 2, 60, "#a9e060", 0.5, 8);
  text(ctx, stage.name, VW / 2, 74, "#fff3d6", 0.5, 8);
  ctx.drawSprite("pip", VW / 2 - 16, 96, { frame: Math.floor(time * 2) % 2 });
  text(ctx, "×" + g.lives, VW / 2 - 2, 101, "#fff3d6", 0, 8);
  text(ctx, "★" + g.seeds + "  " + pad6(g.score), VW / 2, 132, "#8b79b9", 0.5, 8);
}

/** The title over the attract mode: a waving logo, the best score. */
function title(ctx: CanvasContext, best: number, time: number): void {
  "worklet";
  // Darken the top for the logo.
  ctx.fillStyle = INK;
  ctx.globalAlpha = 0.45;
  ctx.fillRect(0, 22, VW, 52);
  ctx.globalAlpha = 1;
  const word = "SPROUTLING";
  const size = 16, adv = 12;
  const x0 = VW / 2 - (word.length * adv - 2) / 2;
  ctx.textOutline = INK;
  for (let i = 0; i < word.length; i++) {
    const y = 30 + Math.round(Math.sin(time * 3.2 - i * 0.55) * 2.5);
    ctx.font = size + "px pixel";
    ctx.textAlign = "left";
    ctx.textBaseline = "top";
    ctx.fillStyle = "#2b6a48";
    ctx.fillText(word[i], Math.round(x0 + i * adv) + 1, y + 2);
    ctx.fillStyle = i % 2 === 0 ? "#a9e060" : "#ffd447";
    ctx.fillText(word[i], Math.round(x0 + i * adv), y);
  }
  ctx.textOutline = null;
  text(ctx, "A TINY 8-BIT ADVENTURE", VW / 2, 54, "#fff3d6", 0.5, 8);
  if (best > 0) text(ctx, "BEST " + pad6(best), VW / 2, 64, "#f59cbf", 0.5, 8);
}

function clearCard(ctx: CanvasContext, g: Game, time: number): void {
  "worklet";
  if (g.pt < 0.6) return;
  const word = "CLEAR!";
  const adv = 12;
  const x0 = VW / 2 - (word.length * adv - 2) / 2;
  ctx.textOutline = INK;
  ctx.font = "16px pixel";
  ctx.textAlign = "left";
  ctx.textBaseline = "top";
  const t = g.pt - 0.6;
  for (let i = 0; i < word.length; i++) {
    const appear = Math.max(0, Math.min(1, (t - i * 0.04) * 6));
    if (appear <= 0) continue;
    const drop = Math.round((1 - appear) * -20 + Math.sin(time * 6 - i * 0.6) * 1.5);
    ctx.fillStyle = PARTY[i % 4];
    ctx.fillText(word[i], Math.round(x0 + i * adv), 44 + drop);
  }
  ctx.textOutline = INK;
  text(ctx, "STAGE " + (g.stage + 1), VW / 2, 34, "#fff3d6", 0.5, 8);
  if (g.pt > 1.6) text(ctx, "TIME BONUS " + Math.ceil(g.tally) + "×10", VW / 2, 68, "#fff3d6", 0.5, 8);
  ctx.textOutline = null;
}

function endCard(ctx: CanvasContext, g: Game, best: number, time: number): void {
  "worklet";
  ctx.fillStyle = INK;
  ctx.globalAlpha = Math.min(0.8, g.pt * 1.5);
  ctx.fillRect(0, 0, VW, VH);
  ctx.globalAlpha = 1;
  const win = g.phase === WIN;
  const word = win ? "BLOOMED!" : "GAME OVER";
  if (win && g.pt > 0.2) text(ctx, "EVERY FLOWER IS AWAKE", VW / 2, 22, "#a9e060", 0.5, 8);
  const adv = 12;
  const x0 = VW / 2 - (word.length * adv - 2) / 2;
  ctx.textOutline = INK;
  ctx.font = "16px pixel";
  ctx.textAlign = "left";
  ctx.textBaseline = "top";
  for (let i = 0; i < word.length; i++) {
    const appear = Math.max(0, Math.min(1, (g.pt - 0.2 - i * 0.06) * 5));
    if (appear <= 0) continue;
    const y = 34 + Math.round((1 - appear) * -30 + (win ? Math.sin(time * 5 - i * 0.6) * 2 : 0));
    ctx.fillStyle = win ? PARTY[i % 4] : "#d8433d";
    ctx.fillText(word[i], Math.round(x0 + i * adv), y);
  }
  if (g.pt > 0.9) {
    text(ctx, "SCORE", VW / 2, 62, "#8b79b9", 0.5, 8);
    text(ctx, pad6(g.score), VW / 2, 72, "#fff3d6", 0.5, 16);
    const record = g.score >= best && g.score > 0;
    if (record && Math.floor(time * 3) % 3 !== 0) text(ctx, "NEW BEST!", VW / 2, 92, "#ffd447", 0.5, 8);
    else if (!record) text(ctx, "BEST " + pad6(best), VW / 2, 92, "#f59cbf", 0.5, 8);
  }
  ctx.textOutline = null;
}

/** Everything, every frame. */
export function drawGame(ctx: CanvasContext, g: Game, best: number, time: number): void {
  "worklet";
  if (g.phase === INTRO && !g.demo && g.pt < 1.9) {
    card(ctx, g, time);
    return;
  }
  sky(ctx, g, time);
  world(ctx, g, time);
  if (g.flash > 0) {
    ctx.globalAlpha = Math.min(0.55, g.flash);
    ctx.fillStyle = g.flashC;
    ctx.fillRect(0, 0, VW, VH);
    ctx.globalAlpha = 1;
  }
  if (g.demo) {
    title(ctx, best, time);
  } else {
    hud(ctx, g);
    if (g.phase === CLEAR) clearCard(ctx, g, time);
    if (g.phase === OVER || g.phase === WIN) endCard(ctx, g, best, time);
  }
  curtain(ctx, g.wipe);
}
