// The ball's physics, as worklets (they run in the canvas's game step on the
// main thread). Plain functions too, so a script on a Mac can play the holes
// to check they're fair.

export type Pt = [number, number];

export type Mover = { w: number; h: number; from: Pt; to: Pt; period: number };
export type Spinner = { x: number; y: number; len: number; speed: number };

export type Level = {
  name: string;
  tip: string;
  par: number;
  ball: Pt;
  hole: Pt;
  /** Closed polygons: the first is the course's edge, the rest solid blocks. */
  walls: Pt[][];
  sand: Pt[][];
  water: Pt[][];
  /** [x, y, radius] */
  bumpers: [number, number, number][];
  /** [x, y, degrees] (0 points right, 90 down) */
  boosts: [number, number, number][];
  /** [ax, ay, bx, by]: linked swirls */
  portals: [number, number, number, number][];
  movers: Mover[];
  spinners: Spinner[];
  /** Shots that sink it (for the title screen): [angle in radians, power 0…1]. */
  demo: [number, number][];
};

export const W = 360;
export const H = 540;
export const BALL_R = 7;
export const HOLE_R = 10;
export const MAX_SPEED = 640;
export const BOOST_R = 18;
export const PORTAL_R = 13;

// Events the step reports in g.ev (flat: type, x, y, strength).
export const EV_WALL = 1;
export const EV_BUMP = 2;
export const EV_SPLASH = 3;
export const EV_SINK = 4;
export const EV_BOOST = 5;
export const EV_WARP = 6;
export const EV_STOP = 7;
export const EV_SAND = 8;
export const EV_LIP = 9;

export type Ball = {
  bx: number; by: number; vx: number; vy: number;
  time: number;
  rolling: boolean;
  inSand: boolean;
  inBoost: number;
  portalLock: number;
  lipped: boolean;
  bumpT: number[];
  ev: number[];
};

/** Where an eraser is at time t (it eases back and forth). */
export function moverPos(m: Mover, t: number): Pt {
  "worklet";
  const k = (1 - Math.cos((t / m.period) * Math.PI * 2)) / 2;
  return [m.from[0] + (m.to[0] - m.from[0]) * k, m.from[1] + (m.to[1] - m.from[1]) * k];
}

export function spinnerAngle(s: Spinner, t: number): number {
  "worklet";
  return t * s.speed;
}

export function inPoly(poly: Pt[], x: number, y: number): boolean {
  "worklet";
  let inside = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const xi = poly[i][0], yi = poly[i][1], xj = poly[j][0], yj = poly[j][1];
    if (yi > y !== yj > y && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

/** Pushes the ball out of a segment (thickened by `rad`) and bounces it; returns the impact speed. */
export function hitSeg(g: Ball, ax: number, ay: number, bx: number, by: number, rad: number, e: number, mvx: number, mvy: number): number {
  "worklet";
  const dx = bx - ax, dy = by - ay;
  const l2 = dx * dx + dy * dy;
  let t = l2 > 0 ? ((g.bx - ax) * dx + (g.by - ay) * dy) / l2 : 0;
  t = t < 0 ? 0 : t > 1 ? 1 : t;
  const px = ax + dx * t, py = ay + dy * t;
  let nx = g.bx - px, ny = g.by - py;
  const d = Math.sqrt(nx * nx + ny * ny);
  if (d >= rad || d < 1e-6) return 0;
  nx /= d; ny /= d;
  g.bx = px + nx * rad;
  g.by = py + ny * rad;
  const rvx = g.vx - mvx, rvy = g.vy - mvy;
  const vn = rvx * nx + rvy * ny;
  if (vn >= 0) return 0;
  g.vx -= (1 + e) * vn * nx;
  g.vy -= (1 + e) * vn * ny;
  // A little scrape along the wall.
  const tx = -ny, ty = nx;
  const vt = (g.vx - mvx) * tx + (g.vy - mvy) * ty;
  g.vx -= vt * 0.06 * tx;
  g.vy -= vt * 0.06 * ty;
  return -vn;
}

function polyHits(g: Ball, poly: Pt[], ox: number, oy: number, e: number, mvx: number, mvy: number): number {
  "worklet";
  let best = 0;
  for (let i = 0; i < poly.length; i++) {
    const a = poly[i], b = poly[(i + 1) % poly.length];
    const v = hitSeg(g, a[0] + ox, a[1] + oy, b[0] + ox, b[1] + oy, BALL_R, e, mvx, mvy);
    if (v > best) best = v;
  }
  return best;
}

/** The eraser's rectangle as a polygon around its center. */
export function moverPoly(m: Mover): Pt[] {
  "worklet";
  const hw = m.w / 2, hh = m.h / 2;
  return [[-hw, -hh], [hw, -hh], [hw, hh], [-hw, hh]];
}

function emit(g: Ball, type: number, x: number, y: number, s: number) {
  "worklet";
  g.ev.push(type, x, y, s);
}

/** One fixed step (1/60 s) of the ball, in 4 substeps. */
export function stepBall(g: Ball, L: Level, dt: number) {
  "worklet";
  const SUB = 4;
  const h = dt / SUB;
  for (let s = 0; s < SUB; s++) {
    g.time += h;
    if (!g.rolling) continue;
    g.bx += g.vx * h;
    g.by += g.vy * h;

    // Walls.
    let wallHit = 0;
    for (let i = 0; i < L.walls.length; i++) {
      const v = polyHits(g, L.walls[i], 0, 0, 0.72, 0, 0);
      if (v > wallHit) wallHit = v;
    }
    // Erasers (moving blocks).
    for (let i = 0; i < L.movers.length; i++) {
      const m = L.movers[i];
      const p = moverPos(m, g.time);
      const p2 = moverPos(m, g.time + 0.01);
      const v = polyHits(g, moverPoly(m), p[0], p[1], 0.75, (p2[0] - p[0]) * 100, (p2[1] - p[1]) * 100);
      if (v > wallHit) wallHit = v;
    }
    // Pencils (spinning bars).
    for (let i = 0; i < L.spinners.length; i++) {
      const sp = L.spinners[i];
      const a = spinnerAngle(sp, g.time);
      const cx = Math.cos(a) * sp.len, cy = Math.sin(a) * sp.len;
      const ax = sp.x - cx, ay = sp.y - cy, bx = sp.x + cx, by = sp.y + cy;
      const dx = bx - ax, dy = by - ay;
      let t = ((g.bx - ax) * dx + (g.by - ay) * dy) / (dx * dx + dy * dy);
      t = t < 0 ? 0 : t > 1 ? 1 : t;
      const px = ax + dx * t, py = ay + dy * t;
      const mvx = -sp.speed * (py - sp.y), mvy = sp.speed * (px - sp.x);
      const v = hitSeg(g, ax, ay, bx, by, BALL_R + 4, 0.8, mvx, mvy);
      if (v > wallHit) wallHit = v;
    }
    if (wallHit > 25) emit(g, EV_WALL, g.bx, g.by, wallHit);

    // Bumpers kick.
    for (let i = 0; i < L.bumpers.length; i++) {
      const b = L.bumpers[i];
      let nx = g.bx - b[0], ny = g.by - b[1];
      const d = Math.sqrt(nx * nx + ny * ny);
      const rad = b[2] + BALL_R;
      if (d < rad && d > 1e-6) {
        nx /= d; ny /= d;
        g.bx = b[0] + nx * rad;
        g.by = b[1] + ny * rad;
        const vn = g.vx * nx + g.vy * ny;
        if (vn < 0) {
          g.vx -= 2 * vn * nx;
          g.vy -= 2 * vn * ny;
        }
        g.vx += nx * 170;
        g.vy += ny * 170;
        g.bumpT[i] = 1;
        emit(g, EV_BUMP, b[0] + nx * b[2], b[1] + ny * b[2], i);
      }
    }

    // Arrows push.
    let onBoost = -1;
    for (let i = 0; i < L.boosts.length; i++) {
      const b = L.boosts[i];
      const dx = g.bx - b[0], dy = g.by - b[1];
      if (dx * dx + dy * dy < BOOST_R * BOOST_R) {
        onBoost = i;
        const a = (b[2] * Math.PI) / 180;
        g.vx += Math.cos(a) * 2600 * h;
        g.vy += Math.sin(a) * 2600 * h;
      }
    }
    if (onBoost >= 0 && g.inBoost !== onBoost) emit(g, EV_BOOST, g.bx, g.by, onBoost);
    g.inBoost = onBoost;

    // Swirls: in one, out the other.
    if (g.portalLock >= 0) {
      const p = L.portals[g.portalLock >> 1];
      const ex = (g.portalLock & 1) === 0 ? p[2] : p[0], ey = (g.portalLock & 1) === 0 ? p[3] : p[1];
      const dx = g.bx - ex, dy = g.by - ey;
      if (dx * dx + dy * dy > (PORTAL_R + 10) * (PORTAL_R + 10)) g.portalLock = -1;
    } else {
      for (let i = 0; i < L.portals.length; i++) {
        const p = L.portals[i];
        for (let end = 0; end < 2; end++) {
          const px = end === 0 ? p[0] : p[2], py = end === 0 ? p[1] : p[3];
          const dx = g.bx - px, dy = g.by - py;
          if (dx * dx + dy * dy < (PORTAL_R - 3) * (PORTAL_R - 3)) {
            const qx = end === 0 ? p[2] : p[0], qy = end === 0 ? p[3] : p[1];
            emit(g, EV_WARP, px, py, i);
            g.bx = qx + dx;
            g.by = qy + dy;
            g.portalLock = i * 2 + end;
            break;
          }
        }
        if (g.portalLock >= 0) break;
      }
    }

    // Speed cap.
    let sp = Math.sqrt(g.vx * g.vx + g.vy * g.vy);
    if (sp > 760) { g.vx *= 760 / sp; g.vy *= 760 / sp; sp = 760; }

    // Ink blots.
    for (let i = 0; i < L.water.length; i++) {
      if (inPoly(L.water[i], g.bx, g.by)) {
        g.rolling = false;
        g.vx = 0; g.vy = 0;
        emit(g, EV_SPLASH, g.bx, g.by, sp);
        return;
      }
    }

    // The cup.
    const hx = L.hole[0] - g.bx, hy = L.hole[1] - g.by;
    const hd = Math.sqrt(hx * hx + hy * hy);
    if (hd < HOLE_R - 1 && sp < 330) {
      g.rolling = false;
      emit(g, EV_SINK, L.hole[0], L.hole[1], sp);
      return;
    }
    if (hd < HOLE_R + 7 && sp < 190 && hd > 0.01) {
      g.vx += (hx / hd) * 900 * h;
      g.vy += (hy / hd) * 900 * h;
    }
    if (hd < HOLE_R && sp >= 330 && !g.lipped) {
      // Too fast: it skips over the lip, knocked a little sideways.
      g.lipped = true;
      const side = hx * g.vy - hy * g.vx > 0 ? 1 : -1;
      const c = Math.cos(0.22 * side), sn = Math.sin(0.22 * side);
      const vx = g.vx * c - g.vy * sn, vy = g.vx * sn + g.vy * c;
      g.vx = vx * 0.85; g.vy = vy * 0.85;
      emit(g, EV_LIP, g.bx, g.by, sp);
    }
    if (hd > HOLE_R + 8) g.lipped = false;

    // Rolling resistance: grass, or sand.
    let sand = false;
    for (let i = 0; i < L.sand.length; i++) if (inPoly(L.sand[i], g.bx, g.by)) { sand = true; break; }
    if (sand && !g.inSand) emit(g, EV_SAND, g.bx, g.by, sp);
    g.inSand = sand;
    const k = sand ? 4.2 : 0.75, c = sand ? 240 : 46;
    sp = Math.sqrt(g.vx * g.vx + g.vy * g.vy);
    const next = sp - (k * sp + c) * h;
    if (next <= 4 && onBoost < 0 && !(hd < HOLE_R + 7)) {
      g.vx = 0; g.vy = 0;
      g.rolling = false;
      emit(g, EV_STOP, g.bx, g.by, 0);
      return;
    }
    const f = next > 0 ? next / sp : 0;
    g.vx *= f; g.vy *= f;
  }
}

/** Sends the ball off: angle in radians, power 0…1. */
export function launch(g: Ball, angle: number, power: number) {
  "worklet";
  const speed = 30 + power * (MAX_SPEED - 30);
  g.vx = Math.cos(angle) * speed;
  g.vy = Math.sin(angle) * speed;
  g.rolling = true;
  g.lipped = false;
}
