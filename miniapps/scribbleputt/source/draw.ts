// Drawing the page: ruled paper, the hole in marker and pencil, the ball,
// and the bits of juice (ink splats, paper scraps). All worklets.
import type { CanvasContext, ColorValue } from "swiftjsx";
import { moverPos, moverPoly, spinnerAngle, BALL_R, HOLE_R, BOOST_R, PORTAL_R, type Level, type Pt } from "./physics";

export const INK = "#26324a";
export const PAPER = "#f8f2e2";
export const RULE = "#bcd3ea";
export const MARGIN = "#eaa3a0";
export const GRASS = "#6fae6a";
export const GRASS_WASH = "#e3efcf";
export const SAND = "#d9a64a";
export const SAND_WASH = "#f6e2ae";
export const WATER = "#3f6fc4";
export const RED = "#e5484d";
export const ORANGE = "#f29a3f";
export const PURPLE = "#8a63c9";
export const YELLOW = "#f6cd4c";
export const PINK = "#f3a5b5";
export const SCRAPS: ColorValue[] = ["#e5484d", "#f29a3f", "#f6cd4c", "#6fae6a", "#3f6fc4", "#8a63c9", "#f3a5b5"];

export type Particle = { k: number; x: number; y: number; vx: number; vy: number; life: number; max: number; r: number; rot: number; vr: number; c: ColorValue };
export type Splat = { x: number; y: number; r: number; seed: number };

function polyPath(ctx: CanvasContext, poly: Pt[]) {
  "worklet";
  ctx.beginPath();
  ctx.moveTo(poly[0][0], poly[0][1]);
  for (let i = 1; i < poly.length; i++) ctx.lineTo(poly[i][0], poly[i][1]);
  ctx.closePath();
}

/** Cream paper with blue rules and a red margin, in view points, from y0 down. */
export function drawPaper(ctx: CanvasContext, w: number, h: number, y0 = 0) {
  "worklet";
  ctx.roughness = 0;
  ctx.hachure = 0;
  ctx.globalAlpha = 1;
  ctx.fillStyle = PAPER;
  ctx.fillRect(0, y0, w, h - y0);
  ctx.lineWidth = 1;
  ctx.strokeStyle = RULE;
  ctx.beginPath();
  for (let y = 70; y < h; y += 28) {
    if (y < y0) continue;
    ctx.moveTo(0, y);
    ctx.lineTo(w, y);
  }
  ctx.stroke();
  ctx.strokeStyle = MARGIN;
  ctx.lineWidth = 1.2;
  ctx.beginPath();
  ctx.moveTo(26, y0); ctx.lineTo(26, h);
  ctx.moveTo(30, y0); ctx.lineTo(30, h);
  ctx.stroke();
}

/** Everything that doesn't move by itself: fairway, sand, blots, blocks, splats. */
export function drawCourse(ctx: CanvasContext, L: Level, splats: Splat[]) {
  "worklet";
  ctx.lineCap = "round";
  ctx.lineJoin = "round";
  // Fairway: a pale wash, green pencil hatching, an ink edge.
  ctx.roughness = 0;
  ctx.hachure = 0;
  ctx.globalAlpha = 0.9;
  polyPath(ctx, L.walls[0]);
  ctx.fill(GRASS_WASH);
  ctx.globalAlpha = 0.55;
  ctx.roughness = 1.2;
  ctx.hachure = 11;
  ctx.hachureAngle = -38;
  ctx.lineWidth = 1.3;
  polyPath(ctx, L.walls[0]);
  ctx.fill(GRASS);
  ctx.globalAlpha = 1;
  ctx.hachure = 0;

  // Sand.
  for (let i = 0; i < L.sand.length; i++) {
    ctx.roughness = 0.8;
    polyPath(ctx, L.sand[i]);
    ctx.fill(SAND_WASH);
    ctx.hachure = 4.5;
    ctx.hachureAngle = 62;
    ctx.lineWidth = 1;
    ctx.globalAlpha = 0.8;
    polyPath(ctx, L.sand[i]);
    ctx.fill(SAND);
    ctx.globalAlpha = 1;
    ctx.hachure = 0;
    ctx.lineWidth = 1.4;
    polyPath(ctx, L.sand[i]);
    ctx.stroke(SAND);
  }

  // Ink blots.
  for (let i = 0; i < L.water.length; i++) {
    const p = L.water[i];
    ctx.roughness = 1.4;
    polyPath(ctx, p);
    ctx.fill(WATER);
    ctx.lineWidth = 2;
    polyPath(ctx, p);
    ctx.stroke(INK);
    // Little drips around it.
    let cx = 0, cy = 0;
    for (let j = 0; j < p.length; j++) { cx += p[j][0]; cy += p[j][1]; }
    cx /= p.length; cy /= p.length;
    ctx.roughness = 0.6;
    for (let j = 0; j < 3; j++) {
      const q = p[(j * 7 + 2) % p.length];
      const dx = q[0] - cx, dy = q[1] - cy;
      ctx.beginPath();
      ctx.circle(cx + dx * 1.18, cy + dy * 1.18, 2.5 + j);
      ctx.fill(WATER);
    }
  }

  // Ink splats from hard hits (they stay on the page).
  ctx.roughness = 0.7;
  for (let i = 0; i < splats.length; i++) {
    const s = splats[i];
    ctx.globalAlpha = 0.75;
    ctx.beginPath();
    ctx.circle(s.x, s.y, s.r);
    ctx.fill(INK);
    for (let j = 0; j < 5; j++) {
      const a = s.seed + j * 1.9;
      const d = s.r + 2 + ((j * 37 + s.seed * 13) % 7);
      ctx.beginPath();
      ctx.circle(s.x + Math.cos(a) * d, s.y + Math.sin(a) * d, 0.8 + ((j * 3) % 3) * 0.6);
      ctx.fill(INK);
    }
  }
  ctx.globalAlpha = 1;

  // The edge, in ink, and the solid blocks, cross-hatched.
  ctx.roughness = 2.2;
  ctx.lineWidth = 3.2;
  polyPath(ctx, L.walls[0]);
  ctx.stroke(INK);
  for (let i = 1; i < L.walls.length; i++) {
    ctx.roughness = 1;
    ctx.hachure = 4;
    ctx.hachureAngle = 45;
    ctx.lineWidth = 1.2;
    polyPath(ctx, L.walls[i]);
    ctx.fill(INK);
    ctx.hachure = 0;
    ctx.roughness = 1.4;
    ctx.lineWidth = 2.6;
    polyPath(ctx, L.walls[i]);
    ctx.stroke(INK);
  }
}

/** Things that move or animate: arrows, swirls, the cup and flag, bumpers, erasers, pencils. */
export function drawProps(ctx: CanvasContext, L: Level, t: number, bumpT: number[], sinking: number) {
  "worklet";
  // Arrows.
  for (let i = 0; i < L.boosts.length; i++) {
    const b = L.boosts[i];
    ctx.save();
    ctx.translate(b[0], b[1]);
    ctx.rotate((b[2] * Math.PI) / 180);
    ctx.roughness = 0.9;
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.circle(0, 0, BOOST_R);
    ctx.stroke(ORANGE);
    ctx.lineWidth = 3.2;
    ctx.roughness = 0.6;
    const phase = (t * 1.6) % 1;
    for (let k = 0; k < 3; k++) {
      const x = -9 + k * 8;
      const pulse = Math.max(0, 1 - Math.abs(((k / 3 - phase + 1) % 1) - 0.5) * 2.2);
      ctx.globalAlpha = 0.35 + 0.65 * pulse;
      ctx.beginPath();
      ctx.moveTo(x - 4, -7);
      ctx.lineTo(x + 3, 0);
      ctx.lineTo(x - 4, 7);
      ctx.stroke(ORANGE);
    }
    ctx.globalAlpha = 1;
    ctx.restore();
  }

  // Swirls.
  for (let i = 0; i < L.portals.length; i++) {
    const p = L.portals[i];
    for (let end = 0; end < 2; end++) {
      ctx.save();
      ctx.translate(end === 0 ? p[0] : p[2], end === 0 ? p[1] : p[3]);
      ctx.rotate(t * (end === 0 ? 2.2 : -2.2));
      ctx.roughness = 0;
      ctx.globalAlpha = 0.25;
      ctx.beginPath();
      ctx.circle(0, 0, PORTAL_R + 2);
      ctx.fill(PURPLE);
      ctx.globalAlpha = 1;
      ctx.roughness = 0.7;
      ctx.lineWidth = 2.2;
      ctx.beginPath();
      for (let k = 0; k <= 26; k++) {
        const a = k * 0.62, r = 1 + k * 0.5;
        if (k === 0) ctx.moveTo(Math.cos(a) * r, Math.sin(a) * r);
        else ctx.lineTo(Math.cos(a) * r, Math.sin(a) * r);
      }
      ctx.stroke(PURPLE);
      ctx.restore();
    }
  }

  // The cup and its flag.
  const hx = L.hole[0], hy = L.hole[1];
  ctx.roughness = 0.8;
  ctx.beginPath();
  ctx.ellipse(hx, hy, HOLE_R + 2, HOLE_R + 1);
  ctx.fill("#f8f2e2");
  ctx.beginPath();
  ctx.ellipse(hx, hy, HOLE_R, HOLE_R - 1);
  ctx.fill(INK);
  ctx.lineWidth = 1.5;
  ctx.beginPath();
  ctx.ellipse(hx, hy, HOLE_R + 2, HOLE_R + 1);
  ctx.stroke(INK);
  // Pole (leans and springs back when the ball drops in).
  const lean = Math.sin(t * 2) * 0.03 + Math.sin(sinking * 14) * (1 - sinking) * 0.25 * (sinking > 0 ? 1 : 0);
  ctx.save();
  ctx.translate(hx + 2, hy);
  ctx.rotate(lean);
  ctx.roughness = 0.8;
  ctx.lineWidth = 2.2;
  ctx.beginPath();
  ctx.moveTo(0, 0);
  ctx.lineTo(0, -46);
  ctx.stroke(INK);
  // A waving flag (smooth, so it doesn't jitter).
  ctx.roughness = 0;
  ctx.beginPath();
  ctx.moveTo(0, -46);
  for (let k = 1; k <= 6; k++) {
    const x = k * 4;
    ctx.lineTo(x, -46 + Math.sin(t * 5 - k * 0.8) * 1.6 * (k / 6));
  }
  for (let k = 6; k >= 0; k--) {
    const x = k * 4;
    ctx.lineTo(x * 0.92, -32 + Math.sin(t * 5 - k * 0.8) * 1.6 * (k / 6) - (6 - k) * 0.2);
  }
  ctx.closePath();
  ctx.fill(RED);
  ctx.lineWidth = 1.4;
  ctx.stroke(INK);
  ctx.restore();

  // Bumpers.
  for (let i = 0; i < L.bumpers.length; i++) {
    const b = L.bumpers[i];
    const k = bumpT[i] || 0;
    const s = 1 + Math.sin(k * Math.PI) * 0.25;
    ctx.save();
    ctx.translate(b[0], b[1]);
    ctx.scale(s, s);
    ctx.roughness = 1;
    ctx.beginPath();
    ctx.circle(0, 0, b[2]);
    ctx.fill(k > 0.5 ? "#ff8a8d" : RED);
    ctx.hachure = 3.5;
    ctx.hachureAngle = -30;
    ctx.lineWidth = 1;
    ctx.globalAlpha = 0.35;
    ctx.beginPath();
    ctx.circle(0, 0, b[2]);
    ctx.fill("#7a1d24");
    ctx.globalAlpha = 1;
    ctx.hachure = 0;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.circle(0, 0, b[2]);
    ctx.stroke(INK);
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    ctx.circle(0, 0, b[2] * 0.45);
    ctx.stroke(INK);
    ctx.restore();
  }

  // Erasers.
  for (let i = 0; i < L.movers.length; i++) {
    const m = L.movers[i];
    const p = moverPos(m, t);
    const hw = m.w / 2, hh = m.h / 2;
    ctx.save();
    ctx.translate(p[0], p[1]);
    ctx.roughness = 1;
    ctx.globalAlpha = 0.18;
    ctx.beginPath();
    ctx.roundRect(-hw + 3, -hh + 4, m.w, m.h, 5);
    ctx.fill(INK);
    ctx.globalAlpha = 1;
    ctx.beginPath();
    ctx.roundRect(-hw, -hh, m.w, m.h, 5);
    ctx.fill(PINK);
    ctx.beginPath();
    ctx.rect(-hw * 0.25, -hh, m.w * 0.42, m.h);
    ctx.fill("#5b86c9");
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.roundRect(-hw, -hh, m.w, m.h, 5);
    ctx.stroke(INK);
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.moveTo(-hw * 0.25, -hh); ctx.lineTo(-hw * 0.25, hh);
    ctx.moveTo(-hw * 0.25 + m.w * 0.42, -hh); ctx.lineTo(-hw * 0.25 + m.w * 0.42, hh);
    ctx.stroke(INK);
    ctx.restore();
    void moverPoly;
  }

  // Pencils.
  for (let i = 0; i < L.spinners.length; i++) {
    const s = L.spinners[i];
    const a = spinnerAngle(s, t);
    const len = s.len;
    ctx.save();
    ctx.translate(s.x, s.y);
    ctx.rotate(a);
    ctx.roughness = 0.9;
    ctx.globalAlpha = 0.18;
    ctx.beginPath();
    ctx.rect(-len + 3, -5, len * 2, 12);
    ctx.fill(INK);
    ctx.globalAlpha = 1;
    // Body.
    ctx.beginPath();
    ctx.rect(-len + 14, -6, len * 2 - 30, 12);
    ctx.fill(YELLOW);
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(-len + 14, -2); ctx.lineTo(len - 16, -2);
    ctx.moveTo(-len + 14, 2); ctx.lineTo(len - 16, 2);
    ctx.stroke("#c99a1e");
    // Eraser end and band.
    ctx.beginPath();
    ctx.roundRect(-len, -6, 10, 12, 3);
    ctx.fill(PINK);
    ctx.beginPath();
    ctx.rect(-len + 9, -6, 6, 12);
    ctx.fill("#a9b4c2");
    // Sharpened tip.
    ctx.beginPath();
    ctx.moveTo(len - 16, -6); ctx.lineTo(len, 0); ctx.lineTo(len - 16, 6); ctx.closePath();
    ctx.fill("#efcf9f");
    ctx.beginPath();
    ctx.moveTo(len - 6, -2.2); ctx.lineTo(len, 0); ctx.lineTo(len - 6, 2.2); ctx.closePath();
    ctx.fill(INK);
    ctx.lineWidth = 1.8;
    ctx.beginPath();
    ctx.moveTo(-len + 3, -6); ctx.lineTo(len - 16, -6); ctx.lineTo(len, 0); ctx.lineTo(len - 16, 6); ctx.lineTo(-len + 3, 6);
    ctx.quadraticCurveTo(-len, 6, -len, 0);
    ctx.quadraticCurveTo(-len, -6, -len + 3, -6);
    ctx.stroke(INK);
    // Hub.
    ctx.beginPath();
    ctx.circle(0, 0, 3);
    ctx.fill(INK);
    ctx.restore();
  }
}

/** Dot, the ball: squashed along its last hit, looking where it's going. */
export function drawBall(ctx: CanvasContext, x: number, y: number, scale: number, sq: number, sqA: number, lookX: number, lookY: number, blink: boolean) {
  "worklet";
  if (scale <= 0.01) return;
  ctx.save();
  ctx.translate(x, y);
  // Shadow.
  ctx.roughness = 0;
  ctx.globalAlpha = 0.18 * scale;
  ctx.beginPath();
  ctx.ellipse(2, 3, BALL_R * scale, BALL_R * 0.8 * scale);
  ctx.fill(INK);
  ctx.globalAlpha = 1;
  ctx.rotate(sqA);
  ctx.scale(scale * (1 - sq * 0.45), scale * (1 + sq * 0.35));
  ctx.rotate(-sqA);
  ctx.roughness = 0.6;
  ctx.beginPath();
  ctx.circle(0, 0, BALL_R);
  ctx.fill("#ffffff");
  ctx.lineWidth = 1.8;
  ctx.beginPath();
  ctx.circle(0, 0, BALL_R);
  ctx.stroke(INK);
  // Eyes.
  ctx.roughness = 0;
  const ex = lookX * 2.2, ey = lookY * 2.2;
  if (blink) {
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.moveTo(-3.6 + ex, -1 + ey); ctx.lineTo(-1.2 + ex, -1 + ey);
    ctx.moveTo(1.2 + ex, -1 + ey); ctx.lineTo(3.6 + ex, -1 + ey);
    ctx.stroke(INK);
  } else {
    ctx.beginPath();
    ctx.ellipse(-2.3 + ex, -1 + ey, 1.15, 1.6);
    ctx.ellipse(2.3 + ex, -1 + ey, 1.15, 1.6);
    ctx.fill(INK);
  }
  ctx.restore();
}

/** The aim: a dotted pencil arrow, greener for soft and redder for hard. */
export function drawAim(ctx: CanvasContext, x: number, y: number, angle: number, power: number, t: number) {
  "worklet";
  const dx = Math.cos(angle), dy = Math.sin(angle);
  const len = 22 + power * 120;
  const col = power < 0.45 ? GRASS : power < 0.8 ? ORANGE : RED;
  ctx.save();
  ctx.translate(x, y);
  ctx.rotate(angle);
  ctx.roughness = 0;
  ctx.lineCap = "round";
  ctx.lineWidth = 3.4;
  ctx.setLineDash([0.1, 8]);
  ctx.beginPath();
  ctx.moveTo(BALL_R + 6 - ((t * 24) % 8), 0);
  ctx.lineTo(len, 0);
  ctx.stroke(col);
  ctx.setLineDash([]);
  ctx.roughness = 0.8;
  ctx.lineWidth = 2.6;
  ctx.beginPath();
  ctx.moveTo(len - 9, -7);
  ctx.lineTo(len + 1, 0);
  ctx.lineTo(len - 9, 7);
  ctx.stroke(col);
  // The pull: a faint pencil band behind the ball.
  ctx.roughness = 0;
  ctx.globalAlpha = 0.35;
  ctx.lineWidth = 1.2;
  ctx.beginPath();
  ctx.moveTo(-BALL_R - 2, 0);
  ctx.lineTo(-BALL_R - 2 - power * 46, 0);
  ctx.stroke(INK);
  ctx.globalAlpha = 1;
  ctx.restore();
  void dx; void dy;
}

export function drawTrail(ctx: CanvasContext, trail: number[]) {
  "worklet";
  if (trail.length < 4) return;
  ctx.roughness = 0;
  ctx.lineWidth = 1.3;
  ctx.setLineDash([3, 5]);
  ctx.globalAlpha = 0.4;
  ctx.beginPath();
  let pen = false;
  for (let i = 0; i < trail.length; i += 2) {
    const x = trail[i], y = trail[i + 1];
    if (x !== x) { pen = false; continue; }
    if (pen) ctx.lineTo(x, y); else ctx.moveTo(x, y);
    pen = true;
  }
  ctx.stroke("#6b6f7a");
  ctx.setLineDash([]);
  ctx.globalAlpha = 1;
}

export function drawParticles(ctx: CanvasContext, parts: Particle[]) {
  "worklet";
  ctx.roughness = 0;
  for (let i = 0; i < parts.length; i++) {
    const p = parts[i];
    const life = p.life / p.max;
    if (p.k === 0) {
      // Ink droplet.
      ctx.globalAlpha = Math.min(1, life * 2);
      ctx.beginPath();
      ctx.circle(p.x, p.y, p.r * (0.4 + life * 0.6));
      ctx.fill(p.c);
    } else if (p.k === 1) {
      // A scrap of paper, fluttering.
      ctx.save();
      ctx.translate(p.x, p.y);
      ctx.rotate(p.rot);
      ctx.scale(1, Math.cos(p.rot * 2.3));
      ctx.globalAlpha = Math.min(1, life * 3);
      ctx.fillStyle = p.c;
      ctx.fillRect(-p.r, -p.r * 0.6, p.r * 2, p.r * 1.2);
      ctx.restore();
    } else if (p.k === 2) {
      // A ring.
      ctx.globalAlpha = life;
      ctx.lineWidth = 2 * life + 0.5;
      ctx.beginPath();
      ctx.circle(p.x, p.y, p.r + (1 - life) * 22);
      ctx.stroke(p.c);
    } else {
      // A pencil scribble star (sparkle).
      ctx.globalAlpha = life;
      ctx.lineWidth = 1.6;
      ctx.save();
      ctx.translate(p.x, p.y);
      ctx.rotate(p.rot);
      const r = p.r * (0.5 + life * 0.5);
      ctx.beginPath();
      ctx.moveTo(-r, 0); ctx.lineTo(r, 0);
      ctx.moveTo(0, -r); ctx.lineTo(0, r);
      ctx.stroke(p.c);
      ctx.restore();
    }
  }
  ctx.globalAlpha = 1;
}

function edgeDist(poly: Pt[], x: number, y: number): number {
  "worklet";
  let best = 1e9;
  for (let i = 0; i < poly.length; i++) {
    const a = poly[i], b = poly[(i + 1) % poly.length];
    const dx = b[0] - a[0], dy = b[1] - a[1];
    let t = ((x - a[0]) * dx + (y - a[1]) * dy) / (dx * dx + dy * dy);
    t = t < 0 ? 0 : t > 1 ? 1 : t;
    const ex = a[0] + dx * t - x, ey = a[1] + dy * t - y;
    const d = Math.sqrt(ex * ex + ey * ey);
    if (d < best) best = d;
  }
  return best;
}

/** Pencil doodles in the empty corners of the page around the hole. */
export function drawDoodles(ctx: CanvasContext, L: Level, t: number) {
  "worklet";
  const edge = L.walls[0];
  let placed = 0;
  const used: number[] = [];
  ctx.roughness = 1;
  ctx.lineWidth = 1.6;
  ctx.lineCap = "round";
  for (let k = 0; k < 40 && placed < 3; k++) {
    // A fixed scatter of spots; the first few that are clear of the course get a doodle.
    const x = 40 + ((k * 137) % 280);
    const y = 50 + ((k * 211 + 30) % 440);
    if (inPolyD(edge, x, y) || edgeDist(edge, x, y) < 40) continue;
    let near = false;
    for (let i = 0; i < used.length; i += 2) if (Math.abs(used[i] - x) < 70 && Math.abs(used[i + 1] - y) < 70) near = true;
    if (near) continue;
    used.push(x, y);
    const kind = (k + L.par + L.name.length) % 5;
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(Math.sin(t * 0.8 + k) * 0.06);
    ctx.strokeStyle = "#8d93a0";
    ctx.beginPath();
    if (kind === 0) {
      // Spiral.
      for (let i = 0; i <= 30; i++) { const a = i * 0.55, r = i * 0.65; if (i === 0) ctx.moveTo(0, 0); else ctx.lineTo(Math.cos(a) * r, Math.sin(a) * r); }
    } else if (kind === 1) {
      // Star.
      for (let i = 0; i <= 5; i++) { const a = -Math.PI / 2 + i * Math.PI * 0.8; if (i === 0) ctx.moveTo(Math.cos(a) * 16, Math.sin(a) * 16); else ctx.lineTo(Math.cos(a) * 16, Math.sin(a) * 16); }
    } else if (kind === 2) {
      // Smiley.
      ctx.circle(0, 0, 15);
      ctx.moveTo(-5, -4); ctx.lineTo(-5, -2);
      ctx.moveTo(5, -4); ctx.lineTo(5, -2);
      ctx.moveTo(-8, 4); ctx.quadraticCurveTo(0, 12, 8, 4);
    } else if (kind === 3) {
      // Little cloud.
      ctx.moveTo(-18, 6);
      ctx.quadraticCurveTo(-22, -6, -9, -6);
      ctx.quadraticCurveTo(-6, -16, 4, -12);
      ctx.quadraticCurveTo(14, -16, 16, -5);
      ctx.quadraticCurveTo(24, 0, 17, 6);
      ctx.closePath();
    } else {
      // Heart.
      ctx.moveTo(0, 12);
      ctx.bezierCurveTo(-20, -2, -10, -16, 0, -6);
      ctx.bezierCurveTo(10, -16, 20, -2, 0, 12);
    }
    ctx.stroke();
    ctx.restore();
    placed++;
  }
}

function inPolyD(poly: Pt[], x: number, y: number): boolean {
  "worklet";
  let inside = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const xi = poly[i][0], yi = poly[i][1], xj = poly[j][0], yj = poly[j][1];
    if (yi > y !== yj > y && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}
