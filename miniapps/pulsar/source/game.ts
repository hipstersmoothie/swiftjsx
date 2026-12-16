// Pulsar's simulation: everything runs in the Canvas `update` worklet on one
// state object (mutated in place). Positions are in points; angles in radians,
// clockwise from +x (the screen's y goes down). Enemies live in polar
// coordinates around the core, so "falling inward" is just r going down.
import { playSfx, haptic, type Sfx, type ColorValue } from "swiftjsx";

// MARK: Palette (index → color). Each color has a hot (near-white) core tint.
export const COL: ColorValue[] = ["#3df5ff", "#ff2bd6", "#ffe14d", "#7dff4d", "#ff8a1f", "#a066ff", "#ff3b5c", "#ffffff"];
export const HOT: ColorValue[] = ["#d9fdff", "#ffd1f5", "#fff27a", "#e2ffd4", "#ffdcb8", "#e6d6ff", "#ffd0d8", "#ffffff"];
export const C_SHIP = 0, C_DART = 1, C_SPIN = 2, C_WEAVE = 3, C_SPLIT = 4, C_BEACON = 5, C_RED = 6, C_WHITE = 7;

// MARK: Enemy kinds
// 0 dart, 1 spinner, 2 weaver, 3 splitter, 4 beacon, 5 shard (a splitter's piece)
export const K_COLOR = [C_DART, C_SPIN, C_WEAVE, C_SPLIT, C_BEACON, C_DART];
export const K_SIZE = [13, 12, 13, 21, 16, 8];
export const K_HP = [1, 1, 2, 5, 3, 1];
export const K_SCORE = [100, 150, 200, 400, 500, 50];
export const K_SPEED = [46, 32, 42, 22, 40, 95];
/** Unit outlines (x, y pairs; +x points at the core for darts). */
export const SHAPES = [
  [1, 0, -0.8, 0.7, -0.35, 0, -0.8, -0.7],
  [1, 0, 0, 1, -1, 0, 0, -1],
  [1, 0, 0, 0.55, -1, 0, 0, -0.55],
  [1, 0, 0.5, 0.866, -0.5, 0.866, -1, 0, -0.5, -0.866, 0.5, -0.866],
  [1, 0, 0.32, 0.32, 0, 1, -0.32, 0.32, -1, 0, -0.32, -0.32, 0, -1, 0.32, -0.32],
  [1, 0, -0.8, 0.7, -0.35, 0, -0.8, -0.7],
];
export const SHIP_SHAPE = [1.1, 0, -0.75, 0.85, -0.3, 0, -0.75, -0.85];

export type Enemy = {
  k: number; r: number; a: number; va: number; vr: number; rot: number; vrot: number;
  hp: number; spawn: number; hit: number; ph: number; fire: number; a0: number; x: number; y: number; dead: boolean;
};
export type Bolt = { x: number; y: number; vx: number; vy: number };
export type Pellet = { x: number; y: number; vx: number; vy: number; rot: number };
/** A line fragment (len > 0, spinning) or a spark (spark: a streak along its velocity). */
export type Particle = { x: number; y: number; vx: number; vy: number; ang: number; va: number; len: number; life: number; max: number; c: number; spark: boolean };
export type Ring = { x: number; y: number; r: number; vr: number; life: number; max: number; c: number; w: number };
export type Warp = { x: number; y: number; r: number; vr: number; amp: number; life: number; max: number };
export type Pop = { x: number; y: number; text: string; life: number; max: number; c: number; size: number };

export type Game = {
  /** 0 attract (plays itself), 1 playing, 2 game over. */
  mode: number;
  started: number;
  titleN: number;
  muted: boolean;
  w: number; h: number; cx: number; cy: number; R: number;
  t: number; ts: number; slow: number; stop: number; shake: number; flash: number; flashC: number;
  beat: number; beatN: number;
  sa: number; sav: number; ta: number; steer: boolean; fireT: number; inv: number; trail: number[]; alive: boolean;
  touchOn: boolean; tx: number; ty: number; lastA: boolean;
  score: number; shown: number; shield: number; combo: number; comboT: number; mult: number; best: number; kills: number;
  nova: number; novaR: number; novaOn: boolean;
  wave: number; waveState: number; waveT: number; toSpawn: number; spawnT: number; spawnA: number; shotN: number;
  en: Enemy[]; bo: Bolt[]; pe: Pellet[]; pa: Particle[]; rings: Ring[]; warps: Warp[]; pops: Pop[];
  banner: string; bannerSub: string; bannerT: number; bannerMax: number; bannerC: number;
  overT: number; over: boolean; deadT: number;
};

export const BPM = 124;

export function newGame(mode: number): Game {
  "worklet";
  return {
    mode, started: 0, titleN: 0, muted: false,
    w: 402, h: 874, cx: 201, cy: 390, R: 112,
    t: 0, ts: 1, slow: 0, stop: 0, shake: 0, flash: 0, flashC: C_WHITE,
    beat: 0, beatN: 0,
    sa: -Math.PI / 2, sav: 0, ta: -Math.PI / 2, steer: false, fireT: 0.4, inv: 0, trail: [], alive: true,
    touchOn: false, tx: 0, ty: 0, lastA: false,
    score: 0, shown: 0, shield: 5, combo: 0, comboT: 0, mult: 1, best: 0, kills: 0,
    nova: mode === 0 ? 0.6 : 0, novaR: 0, novaOn: false,
    wave: 0, waveState: 2, waveT: mode === 0 ? 0.2 : 0.6, toSpawn: 0, spawnT: 0, spawnA: rand(0, 6.28), shotN: 0,
    en: [], bo: [], pe: [], pa: [], rings: [], warps: [], pops: [],
    banner: "", bannerSub: "", bannerT: 0, bannerMax: 1, bannerC: C_SHIP,
    overT: 0, over: false, deadT: 0,
  };
}

/** Resets a game in place (the shared object stays the same). */
export function resetGame(g: Game, mode: number) {
  "worklet";
  const fresh = newGame(mode);
  const keep = { w: g.w, h: g.h, cx: g.cx, cy: g.cy, R: g.R, muted: g.muted, started: g.started, titleN: g.titleN, beat: g.beat, beatN: g.beatN, t: g.t };
  Object.assign(g, fresh, keep);
}

export function sfx(g: Game, spec: Sfx) {
  "worklet";
  if (g.muted || g.mode === 0) return;
  playSfx(spec);
}
function buzz(g: Game, kind: "light" | "medium" | "heavy" | "rigid" | "success" | "error") {
  "worklet";
  if (g.mode === 1) haptic(kind);
}

function rand(a: number, b: number) {
  "worklet";
  return a + Math.random() * (b - a);
}
function wrap(a: number) {
  "worklet";
  while (a > Math.PI) a -= Math.PI * 2;
  while (a < -Math.PI) a += Math.PI * 2;
  return a;
}

// MARK: Effects

export function burst(g: Game, x: number, y: number, c: number, n: number, speed: number) {
  "worklet";
  for (let i = 0; i < n; i++) {
    const a = Math.random() * Math.PI * 2, s = speed * (0.35 + Math.random() * 0.9);
    const max = rand(0.35, 0.8);
    g.pa.push({ x, y, vx: Math.cos(a) * s, vy: Math.sin(a) * s, ang: a, va: 0, len: rand(5, 12), life: max, max, c: Math.random() < 0.25 ? C_WHITE : c, spark: true });
  }
}
/** The enemy's outline breaks into its edges, which fly apart spinning. */
function shatter(g: Game, x: number, y: number, s: number, rot: number, pts: number[], c: number, force: number) {
  "worklet";
  const n = pts.length / 2, cs = Math.cos(rot), sn = Math.sin(rot);
  for (let i = 0; i < n; i++) {
    const j = (i + 1) % n;
    const x1 = pts[i * 2] * s, y1 = pts[i * 2 + 1] * s, x2 = pts[j * 2] * s, y2 = pts[j * 2 + 1] * s;
    const mx = (x1 + x2) / 2, my = (y1 + y2) / 2;
    const wx = x + mx * cs - my * sn, wy = y + mx * sn + my * cs;
    const dx = wx - x, dy = wy - y, d = Math.hypot(dx, dy) || 1;
    const sp = force * rand(0.5, 1.3);
    const max = rand(0.7, 1.3);
    g.pa.push({
      x: wx, y: wy, vx: (dx / d) * sp + rand(-30, 30), vy: (dy / d) * sp + rand(-30, 30),
      ang: Math.atan2(y2 - y1, x2 - x1) + rot, va: rand(-9, 9), len: Math.hypot(x2 - x1, y2 - y1), life: max, max, c, spark: false,
    });
  }
}
export function ring(g: Game, x: number, y: number, c: number, vr: number, max: number, w: number) {
  "worklet";
  g.rings.push({ x, y, r: 4, vr, life: max, max, c, w });
}
export function warp(g: Game, x: number, y: number, amp: number, vr: number, max: number) {
  "worklet";
  if (g.warps.length > 5) g.warps.shift();
  g.warps.push({ x, y, r: 0, vr, amp, life: max, max });
}
export function pop(g: Game, x: number, y: number, text: string, c: number, size: number) {
  "worklet";
  if (g.pops.length > 7) g.pops.shift();
  g.pops.push({ x, y, text, life: 1.1, max: 1.1, c, size });
}
function banner(g: Game, text: string, sub: string, c: number, time: number) {
  "worklet";
  g.banner = text; g.bannerSub = sub; g.bannerC = c; g.bannerT = time; g.bannerMax = time;
}
function slowmo(g: Game, seconds: number) {
  "worklet";
  g.slow = Math.max(g.slow, seconds);
}

// MARK: Waves

function startWave(g: Game, w: number) {
  "worklet";
  g.wave = w;
  g.waveState = 0;
  g.waveT = 1.4;
  g.toSpawn = 5 + w * 3;
  g.spawnT = 1.2;
  banner(g, "WAVE " + w, w === 1 ? "DEFEND THE CORE" : w % 5 === 0 ? "SWARM INBOUND" : "", C_SHIP, 1.9);
  sfx(g, { wave: "pulse", from: "A4", arpeggio: [0, 7, 12], arpeggioRate: 0.06, duration: 0.35, volume: 0.35 });
}

function spawnRadius(g: Game, a: number) {
  "worklet";
  return Math.min(320, Math.max(g.h - g.cy, g.cy) - 20) * rand(0.88, 1);
}

function spawn(g: Game, k: number, a: number, r: number, delay: number) {
  "worklet";
  const speed = K_SPEED[k] * Math.min(2, 0.85 + (g.wave - 1) * 0.11) * (g.mode === 0 ? 0.9 : 1);
  const e: Enemy = {
    k, r, a, va: 0, vr: -speed, rot: rand(0, 6.28), vrot: 0, hp: K_HP[k], spawn: delay, hit: 0, ph: rand(0, 6.28), fire: rand(1.5, 2.5), a0: a,
    x: g.cx + Math.cos(a) * r, y: g.cy + Math.sin(a) * r, dead: false,
  };
  if (k === 1) { e.va = (Math.random() < 0.5 ? -1 : 1) * rand(0.35, 0.6); e.vrot = 3; }
  if (k === 3) e.vrot = 0.8;
  if (k === 4) e.vrot = 1.6;
  g.en.push(e);
}

function pickKind(g: Game) {
  "worklet";
  const w = g.wave;
  const beacons = g.en.filter((e) => e.k === 4).length;
  const weights = [1, w >= 2 ? 0.75 : 0, w >= 3 ? 0.6 : 0, w >= 4 ? 0.32 : 0, w >= 5 && beacons < 2 ? 0.22 : 0];
  let total = 0;
  for (const x of weights) total += x;
  let roll = Math.random() * total;
  for (let i = 0; i < weights.length; i++) { roll -= weights[i]; if (roll <= 0) return i; }
  return 0;
}

function spawnTick(g: Game, dt: number) {
  "worklet";
  if (g.toSpawn <= 0) return;
  g.spawnT -= dt;
  if (g.spawnT > 0) return;
  const w = g.wave;
  g.spawnT = Math.max(0.32, 1.25 - w * 0.09) * rand(0.7, 1.2);
  if (w >= 3 && Math.random() < 0.14 && g.toSpawn >= 4) {
    // A formation: a ring of darts that all warp in at once.
    const n = Math.min(10, 5 + Math.floor(w / 2)), a0 = rand(0, 6.28);
    for (let i = 0; i < n; i++) {
      const a = a0 + (i / n) * Math.PI * 2;
      spawn(g, 0, a, spawnRadius(g, a), 0.8);
    }
    g.toSpawn -= 4;
    g.spawnT += 1.4;
    sfx(g, { wave: "saw", from: 90, to: 400, duration: 0.5, volume: 0.25, vibrato: 2, vibratoRate: 18 });
    return;
  }
  const k = pickKind(g);
  // Enemies come in streams that drift around the core (followable), with
  // the odd jump to the far side so the player has to travel.
  const jump = Math.random() < Math.min(0.3, 0.08 + w * 0.03);
  g.spawnA = jump ? g.sa + Math.PI + rand(-0.8, 0.8) : g.spawnA + rand(-0.9, 0.9) * Math.min(1.6, 0.6 + w * 0.15);
  const a = g.spawnA;
  spawn(g, k, a, spawnRadius(g, a), 0.7);
  g.toSpawn -= 1;
  sfx(g, { wave: "triangle", from: 180, to: 520, duration: 0.18, volume: 0.12 });
}

// MARK: Scoring

function kill(g: Game, e: Enemy, byNova: boolean) {
  "worklet";
  e.dead = true;
  const c = K_COLOR[e.k];
  const s = K_SIZE[e.k];
  shatter(g, e.x, e.y, s, e.rot + (e.k === 0 || e.k === 5 ? e.a + Math.PI : 0), SHAPES[e.k], c, e.k === 3 ? 140 : 95);
  burst(g, e.x, e.y, c, e.k === 3 ? 26 : 12, e.k === 3 ? 320 : 220);
  ring(g, e.x, e.y, c, e.k === 3 ? 260 : 170, e.k === 3 ? 0.6 : 0.35, e.k === 3 ? 3 : 2);
  warp(g, e.x, e.y, e.k === 3 ? 16 : 7, 260, 0.7);
  g.kills += 1;
  if (g.mode !== 2) {
    g.combo += 1;
    g.comboT = 2.4;
    const m = Math.min(8, 1 + Math.floor(g.combo / 6));
    if (m > g.mult) {
      g.mult = m;
      pop(g, g.cx + Math.cos(g.sa) * (g.R + 46), g.cy + Math.sin(g.sa) * (g.R + 46), "X" + m, C_DART, 28);
      sfx(g, { wave: "square", from: 330 + m * 40, arpeggio: [0, 4, 7, 12], arpeggioRate: 0.04, duration: 0.3, volume: 0.3 });
      ring(g, g.cx, g.cy, C_DART, 420, 0.7, 3);
      if (m >= 4) slowmo(g, 0.35);
      buzz(g, "rigid");
    }
    const pts = K_SCORE[e.k] * g.mult;
    if (g.mode === 1) g.score += pts;
    pop(g, e.x, e.y - 14, String(pts), c, e.k === 3 ? 16 : 11);
    g.nova = Math.min(1, g.nova + (byNova ? 0.01 : e.k === 3 ? 0.12 : 0.055));
  }
  const pitch = 1 + Math.min(g.combo, 24) * 0.04;
  if (e.k === 3) {
    // The big one splits into shards.
    for (let i = 0; i < 3; i++) spawn(g, 5, e.a + (i - 1) * 0.22, e.r + 6, 0);
    slowmo(g, 0.45);
    g.shake = Math.max(g.shake, 10);
    g.stop = Math.max(g.stop, 0.05);
    sfx(g, { wave: "noise", from: 900, to: 40, duration: 0.7, crush: 5, volume: 0.55 });
    sfx(g, { wave: "saw", from: 300, to: 40, duration: 0.5, volume: 0.3 });
    buzz(g, "heavy");
  } else {
    g.shake = Math.max(g.shake, 3);
    sfx(g, { wave: "noise", from: Math.round(1600 * pitch), to: 120, duration: 0.22, crush: 6, volume: 0.32 });
    sfx(g, { wave: "square", from: Math.round(520 * pitch), to: Math.round(160 * pitch), duration: 0.09, volume: 0.12, duty: 0.25 });
    buzz(g, "light");
  }
}

function damage(g: Game, x: number, y: number) {
  "worklet";
  if (g.mode === 2) return;
  g.shield -= 1;
  g.combo = 0; g.mult = 1; g.comboT = 0;
  g.shake = 16; g.stop = 0.1; g.flash = 0.55; g.flashC = C_RED;
  slowmo(g, 0.4);
  ring(g, g.cx, g.cy, C_RED, 380, 0.8, 4);
  ring(g, x, y, C_RED, 220, 0.5, 2);
  warp(g, g.cx, g.cy, 22, 340, 1);
  burst(g, x, y, C_RED, 22, 300);
  sfx(g, { wave: "saw", from: 220, to: 35, duration: 0.6, volume: 0.5, vibrato: 3, vibratoRate: 30 });
  sfx(g, { wave: "noise", from: 500, to: 30, duration: 0.6, crush: 4, volume: 0.45 });
  buzz(g, "error");
  if (g.shield <= 0) {
    if (g.mode === 0) { g.shield = 5; return; }
    die(g);
  } else if (g.mode === 1) {
    pop(g, g.cx, g.cy - 70, g.shield === 1 ? "LAST SHIELD" : "SHIELD -1", C_RED, 14);
  }
}

function die(g: Game) {
  "worklet";
  g.mode = 2;
  g.alive = false;
  g.overT = 0;
  g.slow = 1.4;
  g.shake = 26;
  g.flash = 1; g.flashC = C_WHITE;
  // The core and the ship go up together.
  shatter(g, g.cx, g.cy, 26, g.t, SHAPES[3], C_SHIP, 260);
  shatter(g, g.cx, g.cy, 14, -g.t, SHAPES[3], C_WHITE, 180);
  const sx = g.cx + Math.cos(g.sa) * g.R, sy = g.cy + Math.sin(g.sa) * g.R;
  shatter(g, sx, sy, 14, g.sa, SHIP_SHAPE, C_SHIP, 200);
  burst(g, g.cx, g.cy, C_SHIP, 60, 520);
  burst(g, g.cx, g.cy, C_DART, 40, 380);
  for (let i = 0; i < 4; i++) ring(g, g.cx, g.cy, [C_WHITE, C_SHIP, C_DART, C_BEACON][i], 200 + i * 140, 1.6, 4 - i * 0.6);
  warp(g, g.cx, g.cy, 40, 420, 1.6);
  for (const e of g.en) if (e.spawn <= 0) shatter(g, e.x, e.y, K_SIZE[e.k], e.rot, SHAPES[e.k], K_COLOR[e.k], 120);
  g.en.length = 0;
  g.pops.length = 0;
  g.pe.length = 0;
  banner(g, "CORE LOST", "", C_RED, 99);
  if (!g.muted) {
    playSfx({ wave: "noise", from: 1200, to: 20, duration: 2.2, crush: 4, volume: 0.7 });
    playSfx({ wave: "saw", from: 440, to: 30, duration: 1.8, volume: 0.45, vibrato: 1, vibratoRate: 9 });
  }
  haptic("heavy");
}

function fireNova(g: Game) {
  "worklet";
  g.nova = 0;
  g.novaOn = true;
  g.novaR = 20;
  g.flash = 0.7; g.flashC = C_DART;
  g.shake = 14;
  slowmo(g, 0.7);
  warp(g, g.cx, g.cy, 34, 620, 1.2);
  ring(g, g.cx, g.cy, C_WHITE, 900, 0.9, 5);
  banner(g, "NOVA", "", C_DART, 1.0);
  sfx(g, { wave: "saw", from: 60, to: 1800, duration: 0.8, volume: 0.45 });
  sfx(g, { wave: "noise", from: 300, to: 3000, duration: 0.6, crush: 6, volume: 0.35 });
  buzz(g, "heavy");
}

// MARK: The step

export function step(g: Game, pad: { x: number; y: number; a: boolean; b: boolean; source: string | null }, rawDt: number, size: { width: number; height: number }) {
  "worklet";
  g.w = size.width; g.h = size.height;
  g.cx = size.width / 2;
  g.cy = size.height * 0.45;
  g.R = Math.min(118, size.width * 0.29);

  // Beat clock (the song's tempo): a pulse wave leaves the core every beat.
  g.beat += rawDt * (BPM / 60);
  if (g.beat >= 1) {
    g.beat -= 1;
    g.beatN += 1;
    warp(g, g.cx, g.cy, g.beatN % 4 === 0 ? 9 : 5, 320, 1.1);
  }

  // Juice timers run in real time.
  g.flash = Math.max(0, g.flash - rawDt * 2.6);
  g.shake *= Math.pow(0.0025, rawDt);
  if (g.shake < 0.2) g.shake = 0;
  if (g.stop > 0) { g.stop -= rawDt; return; }
  if (g.slow > 0) g.slow -= rawDt;
  const target = g.slow > 0 ? 0.28 : 1;
  g.ts += (target - g.ts) * Math.min(1, rawDt * (target < g.ts ? 30 : 5));
  const dt = rawDt * g.ts;
  g.t += dt;
  const { cx, cy, R } = g;

  // Rolling score counter.
  g.shown += Math.ceil((g.score - g.shown) * 0.2);
  if (g.shown > g.score) g.shown = g.score;

  // MARK: Steering
  if (g.alive) {
    const a = pad.a;
    if (g.mode === 0) {
      // Attract: face the most urgent threat; nova when crowded.
      let best = -1, bestScore = 1e9;
      for (let i = 0; i < g.en.length; i++) {
        const e = g.en[i];
        if (e.spawn > 0 || e.dead) continue;
        const urgency = e.r / Math.max(10, -e.vr) + Math.abs(wrap(e.a - g.sa)) * 0.6;
        if (urgency < bestScore) { bestScore = urgency; best = i; }
      }
      if (best >= 0) { g.ta = g.en[best].a; g.steer = true; }
      if (g.nova >= 1 && g.en.length >= 7) fireNova(g);
    } else if (g.mode === 1) {
      if (g.touchOn) {
        g.ta = Math.atan2(g.ty - cy, g.tx - cx);
        g.steer = true;
      } else if (pad.source === "keyboard" && pad.x !== 0) {
        g.steer = false;
      } else if (Math.abs(pad.x) + Math.abs(pad.y) > 0.3) {
        g.ta = Math.atan2(pad.y, pad.x);
        g.steer = true;
      }
      if (a && !g.lastA && g.nova >= 1) fireNova(g);
      else if (a && !g.lastA) sfx(g, { wave: "square", from: 200, to: 140, duration: 0.08, volume: 0.15 });
    }
    g.lastA = a;

    let want = 0;
    if (g.mode === 1 && pad.source === "keyboard" && pad.x !== 0 && !g.touchOn) want = pad.x * 4.6;
    else if (g.steer) {
      const diff = wrap(g.ta - g.sa);
      want = Math.max(-7.5, Math.min(7.5, diff * 13));
      if (Math.abs(diff) < 0.004) want = 0;
    }
    g.sav += (want - g.sav) * Math.min(1, dt * 18);
    g.sa = wrap(g.sa + g.sav * dt);
    g.trail.unshift(g.sa);
    if (g.trail.length > 16) g.trail.pop();

    // Auto-fire, outward from the ship. More guns at high combos.
    g.fireT -= dt;
    if (g.fireT <= 0 && g.mode !== 2 && g.inv <= 0) {
      g.fireT = 0.105;
      const sx = cx + Math.cos(g.sa) * (R + 10), sy = cy + Math.sin(g.sa) * (R + 10);
      // A touch of aim assist: lock onto an enemy just off the line of fire.
      let aim = g.sa, closest = 0.18;
      for (const e of g.en) {
        if (e.spawn > 0 || e.dead || e.r < R) continue;
        const off = Math.abs(wrap(Math.atan2(e.y - sy, e.x - sx) - g.sa));
        if (off < closest) { closest = off; aim = Math.atan2(e.y - sy, e.x - sx); }
      }
      const spread = g.mult >= 4 ? [-0.13, 0, 0.13] : g.mult >= 2 ? [-0.05, 0.05] : [0];
      for (const off of spread) {
        const d = aim + off;
        g.bo.push({ x: sx, y: sy, vx: Math.cos(d) * 640, vy: Math.sin(d) * 640 });
      }
      g.shotN += 1;
      sfx(g, { wave: "pulse", from: g.shotN % 2 ? 1500 : 1620, to: 600, duration: 0.05, volume: 0.07, duty: 0.2 });
    }
  }

  // MARK: Waves
  if (g.mode !== 2) {
    if (g.waveState === 0) {
      g.waveT -= dt;
      if (g.waveT <= 0) g.waveState = 1;
      spawnTick(g, dt * 0.5);
    } else if (g.waveState === 1) {
      spawnTick(g, dt);
      if (g.toSpawn <= 0 && g.en.length === 0) {
        g.waveState = 2;
        g.waveT = 2.2;
        if (g.wave > 0) {
          const bonus = 250 * g.wave;
          if (g.mode === 1) g.score += bonus;
          const healed = g.shield < 5;
          g.shield = Math.min(5, g.shield + 1);
          banner(g, "WAVE CLEAR", "+" + bonus + (healed ? "  SHIELD +1" : ""), C_WEAVE, 2.0);
          ring(g, cx, cy, C_WEAVE, 500, 1.0, 3);
          sfx(g, { wave: "square", from: "C5", arpeggio: [0, 4, 7, 12, 16], arpeggioRate: 0.07, duration: 0.6, volume: 0.3 });
          buzz(g, "success");
        }
      }
    } else {
      g.waveT -= dt;
      if (g.waveT <= 0) startWave(g, g.mode === 0 ? (g.wave < 3 || g.wave >= 7 ? 3 : g.wave + 1) : g.wave + 1);
    }
  }

  // Combo chain timer.
  if (g.comboT > 0) {
    g.comboT -= dt;
    if (g.comboT <= 0) {
      if (g.mult >= 2 && g.mode === 1) pop(g, cx, cy - R - 40, "CHAIN BROKEN", C_WHITE, 10);
      g.combo = 0; g.mult = 1;
    }
  }
  if (g.inv > 0) g.inv -= dt;
  if (g.bannerT > 0) g.bannerT -= dt;

  // MARK: Bolts
  const limit = Math.hypot(g.w, g.h) * 0.6;
  for (const b of g.bo) { b.x += b.vx * dt; b.y += b.vy * dt; }
  g.bo = g.bo.filter((b) => Math.hypot(b.x - cx, b.y - cy) < limit);

  // MARK: Enemies
  const shipX = cx + Math.cos(g.sa) * R, shipY = cy + Math.sin(g.sa) * R;
  for (const e of g.en) {
    if (e.dead) continue;
    e.hit = Math.max(0, e.hit - dt);
    e.rot += e.vrot * dt;
    if (e.spawn > 0) {
      e.spawn -= dt;
      e.x = cx + Math.cos(e.a) * e.r; e.y = cy + Math.sin(e.a) * e.r;
      continue;
    }
    if (e.k === 2) {
      e.ph += dt * 2.6;
      e.a = e.a0 + Math.sin(e.ph) * 0.42;
    } else if (e.k === 4) {
      // Beacons park in a high orbit and lob pellets at the core.
      const park = R + 95;
      if (e.r > park) e.r += e.vr * dt; else e.va = 0.32;
      e.a += e.va * dt;
      e.fire -= dt;
      if (e.fire <= 0 && e.r <= park + 2) {
        e.fire = Math.max(1.6, 3 - g.wave * 0.1);
        const d = Math.atan2(cy - e.y, cx - e.x);
        g.pe.push({ x: e.x, y: e.y, vx: Math.cos(d) * 62, vy: Math.sin(d) * 62, rot: 0 });
        ring(g, e.x, e.y, C_BEACON, 90, 0.3, 1.5);
        sfx(g, { wave: "sine", from: 900, to: 300, duration: 0.2, volume: 0.15 });
      }
    } else {
      e.a += e.va * dt;
    }
    if (e.k !== 4) e.r += e.vr * dt;
    e.x = cx + Math.cos(e.a) * e.r;
    e.y = cy + Math.sin(e.a) * e.r;
    const s = K_SIZE[e.k];

    // Bolts.
    for (const b of g.bo) {
      if (b.vx === 0 && b.vy === 0) continue;
      if (Math.abs(b.x - e.x) < s + 6 && Math.abs(b.y - e.y) < s + 6 && Math.hypot(b.x - e.x, b.y - e.y) < s + 5) {
        burst(g, b.x, b.y, K_COLOR[e.k], 3, 140);
        b.vx = 0; b.vy = 0; b.x = 1e6;
        e.hp -= 1;
        e.hit = 0.07;
        if (e.hp <= 0) { kill(g, e, false); break; }
        sfx(g, { wave: "square", from: 900, to: 500, duration: 0.04, volume: 0.1 });
      }
    }
    if (e.dead) continue;

    // The ship rams.
    // A collision smashes the enemy but stuns the ship: its guns jam for a moment.
    if (g.alive && g.inv <= 0 && Math.hypot(e.x - shipX, e.y - shipY) < s + 11) {
      e.dead = true;
      shatter(g, e.x, e.y, s, e.rot, SHAPES[e.k], K_COLOR[e.k], 160);
      burst(g, shipX, shipY, C_RED, 16, 260);
      ring(g, shipX, shipY, C_RED, 200, 0.45, 2.5);
      warp(g, shipX, shipY, 14, 300, 0.6);
      g.inv = 0.9;
      g.fireT = 0.9;
      g.sav = -g.sav * 0.6;
      g.combo = 0; g.mult = 1; g.comboT = 0;
      g.shake = Math.max(g.shake, 12); g.stop = 0.06; g.flash = 0.3; g.flashC = C_RED;
      if (g.mode === 1) pop(g, shipX, shipY - 22, "JAMMED", C_RED, 11);
      sfx(g, { wave: "noise", from: 700, to: 60, duration: 0.4, crush: 4, volume: 0.45 });
      sfx(g, { wave: "square", from: 160, to: 70, duration: 0.3, volume: 0.25, vibrato: 4, vibratoRate: 25 });
      buzz(g, "heavy");
      continue;
    }
    // The core.
    if (e.r < 30 + s * 0.5) {
      e.dead = true;
      shatter(g, e.x, e.y, s, e.rot, SHAPES[e.k], K_COLOR[e.k], 140);
      damage(g, e.x, e.y);
    }
  }

  // Nova shockwave.
  if (g.novaOn) {
    g.novaR += 760 * dt;
    for (const e of g.en) {
      if (!e.dead && e.spawn <= 0 && Math.abs(Math.hypot(e.x - cx, e.y - cy) - g.novaR) < 34) kill(g, e, true);
    }
    for (const p of g.pe) if (Math.abs(Math.hypot(p.x - cx, p.y - cy) - g.novaR) < 30) { p.vx = 0; p.vy = 0; p.x = 1e6; }
    if (g.novaR > limit + 40) g.novaOn = false;
  }
  g.en = g.en.filter((e) => !e.dead);

  // MARK: Pellets
  for (const p of g.pe) {
    if (p.x === 1e6) continue;
    p.x += p.vx * dt; p.y += p.vy * dt; p.rot += dt * 6;
    if (g.alive && Math.hypot(p.x - shipX, p.y - shipY) < 16) {
      burst(g, p.x, p.y, C_SHIP, 8, 160);
      ring(g, p.x, p.y, C_SHIP, 120, 0.3, 1.5);
      if (g.mode === 1) g.score += 50 * g.mult;
      pop(g, p.x, p.y - 12, "BLOCK", C_SHIP, 9);
      sfx(g, { wave: "pulse", from: 1800, to: 2600, duration: 0.08, volume: 0.18 });
      p.x = 1e6;
      continue;
    }
    for (const b of g.bo) {
      if (Math.abs(b.x - p.x) < 9 && Math.abs(b.y - p.y) < 9) { b.x = 1e6; b.vx = 0; b.vy = 0; burst(g, p.x, p.y, C_RED, 6, 120); p.x = 1e6; break; }
    }
    if (p.x !== 1e6 && Math.hypot(p.x - cx, p.y - cy) < 32) {
      burst(g, p.x, p.y, C_RED, 10, 200);
      damage(g, p.x, p.y);
      p.x = 1e6;
    }
  }
  g.pe = g.pe.filter((p) => p.x !== 1e6);
  g.bo = g.bo.filter((b) => b.x !== 1e6);

  // MARK: Particles and rings
  const drag = Math.pow(0.12, dt);
  for (const p of g.pa) {
    p.x += p.vx * dt; p.y += p.vy * dt;
    p.vx *= drag; p.vy *= drag;
    p.ang += p.va * dt;
    p.life -= dt;
  }
  g.pa = g.pa.filter((p) => p.life > 0);
  if (g.pa.length > 520) g.pa.splice(0, g.pa.length - 520);
  for (const r of g.rings) { r.r += r.vr * dt; r.vr *= Math.pow(0.3, dt); r.life -= dt; }
  g.rings = g.rings.filter((r) => r.life > 0);
  for (const w of g.warps) { w.r += w.vr * dt; w.life -= rawDt; }
  g.warps = g.warps.filter((w) => w.life > 0);
  for (const p of g.pops) { p.y -= 26 * dt; p.life -= dt; }
  g.pops = g.pops.filter((p) => p.life > 0);

  // Game over: let the explosion play, then tell React.
  if (g.mode === 2) {
    g.overT += rawDt;
    for (const e of g.en) { e.r += 60 * dt; }
    if (g.overT > 1.7 && !g.over && g.started > 0 && g.deadT === 0) { g.over = true; g.deadT = 1; }
  }
}
