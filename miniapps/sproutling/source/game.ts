// Sproutling's game: state, physics, enemies and the attract-mode bot. Every
// function here is a worklet: the Canvas `update` runs `step` 60 times a
// second on the main thread, mutating one state object in place.
import { playSfx, playSound, playNotes, haptic, type ColorValue } from "swiftjsx";
import { STAGES } from "./levels";

export const VW = 144;
export const VH = 192;
const T = 8;

// Feel (pixels, seconds).
const RUN = 82;
const ACCEL_GROUND = 760;
const ACCEL_STOP = 980;
const ACCEL_AIR = 520;
const JUMP = 222;
const GRAV_HOLD = 620;
const GRAV = 1150;
const MAX_FALL = 280;
const COYOTE = 0.09;
const BUFFER = 0.12;
const SPRING_V = 350;
const STOMP_V = 175;
const STOMP_V_HELD = 250;

// Phases.
export const INTRO = 0, PLAY = 1, DYING = 2, CLEAR = 3, OVER = 4, WIN = 5;
// Things in a stage.
export const SEED = 1, HEART = 2, SPRING = 3, STAKE = 4, BLOOM = 5, BEETLE = 6, THISTLE = 7, MOTH = 8;

export type Ent = {
  k: number; x: number; y: number; w: number; h: number; vx: number; vy: number;
  bx: number; by: number; t: number; on: number; st: number; dir: number; awake: number;
};
export type Part = { x: number; y: number; vx: number; vy: number; life: number; max: number; c: ColorValue; s: number; g: number };
export type Pop = { x: number; y: number; t: number; text: string; c: ColorValue };
export type Ev = { t: string; v?: string | null; score?: number; win?: boolean; stage?: number };

export type Game = {
  demo: boolean; mute: boolean; stage: number; rows: string[]; cols: number; nrows: number; W: number; H: number; theme: number;
  hx: number; hy: number; hvx: number; hvy: number; hw: number; hh: number;
  ground: boolean; coyote: number; buf: number; face: number; rising: boolean; springy: boolean; wasJump: boolean;
  sx: number; sy: number; runT: number; inv: number; fallPeak: number;
  ents: Ent[]; parts: Part[]; pops: Pop[];
  camX: number; camY: number; shake: number; freeze: number; flash: number; flashC: ColorValue;
  score: number; seeds: number; lives: number; time: number; cpX: number; cpY: number;
  phase: number; pt: number; wipe: number; t: number;
  combo: number; chain: number; chainT: number; tally: number; tallyT: number;
  bot: { hold: number; wait: number; stuck: number; lastX: number };
  ev: Ev[];
};

function rnd(a: number, b: number): number {
  "worklet";
  return a + Math.random() * (b - a);
}

// MARK: The level

/** A fresh game: the attract mode (`demo`) or a real run from stage 1. */
export function newGame(demo: boolean, mute: boolean): Game {
  "worklet";
  const g: Game = {
    demo, mute, stage: 0, rows: [], cols: 0, nrows: 0, W: 0, H: 0, theme: 0,
    hx: 0, hy: 0, hvx: 0, hvy: 0, hw: 6, hh: 11,
    ground: false, coyote: 0, buf: 0, face: 1, rising: false, springy: false, wasJump: false,
    sx: 1, sy: 1, runT: 0, inv: 0, fallPeak: 0,
    ents: [], parts: [], pops: [],
    camX: 0, camY: 0, shake: 0, freeze: 0, flash: 0, flashC: "#ffffff",
    score: 0, seeds: 0, lives: 3, time: 0, cpX: -1, cpY: -1,
    phase: INTRO, pt: 0, wipe: 1, t: 0,
    combo: 0, chain: 0, chainT: 0, tally: 0, tallyT: 0,
    bot: { hold: 0, wait: 0, stuck: 0, lastX: 0 },
    ev: [],
  };
  loadStage(g, 0);
  return g;
}

/** Puts stage `i` in place: its tiles, things and timer, Pip at the start (or the checkpoint). */
export function loadStage(g: Game, i: number): void {
  "worklet";
  const stage = STAGES[i];
  g.stage = i;
  g.rows = stage.rows;
  g.nrows = stage.rows.length;
  g.cols = stage.rows[0].length;
  g.W = g.cols * T;
  g.H = g.nrows * T;
  g.theme = stage.theme;
  g.time = stage.time;
  g.cpX = -1;
  g.cpY = -1;
  g.ents = [];
  let px = 16, py = 100;
  for (let y = 0; y < g.nrows; y++) {
    const row = g.rows[y];
    for (let x = 0; x < g.cols; x++) {
      const c = row[x];
      const cx = x * T + 4, bottom = (y + 1) * T;
      let e: Ent | null = null;
      if (c === "P") { px = x * T + 1; py = bottom - g.hh; }
      else if (c === "o") e = mk(SEED, cx - 3, y * T, 7, 8);
      else if (c === "h") e = mk(HEART, cx - 4, y * T + 1, 8, 7);
      else if (c === "S") e = mk(SPRING, x * T, bottom - 6, 8, 6);
      else if (c === "C") e = mk(STAKE, x * T, bottom - 16, 8, 16);
      else if (c === "F") e = mk(BLOOM, cx - 8, bottom - 24, 16, 24);
      else if (c === "b") e = mk(BEETLE, cx - 5, bottom - 7, 10, 7);
      else if (c === "z") e = mk(THISTLE, cx - 5, bottom - 9, 10, 9);
      else if (c === "m") e = mk(MOTH, cx - 6, y * T, 12, 8);
      if (e) g.ents.push(e);
    }
  }
  g.cpX = px;
  g.cpY = py;
  placeHero(g, px, py);
}

function mk(k: number, x: number, y: number, w: number, h: number): Ent {
  "worklet";
  return { k, x, y, w, h, vx: 0, vy: 0, bx: x, by: y, t: Math.random() * 6, on: 1, st: 0, dir: -1, awake: 0 };
}

/** Pip at a spot, standing, with the camera on it and enemies back where they started. */
function placeHero(g: Game, x: number, y: number): void {
  "worklet";
  g.hx = x; g.hy = y; g.hvx = 0; g.hvy = 0; g.ground = false; g.face = 1;
  g.rising = false; g.springy = false; g.sx = 1; g.sy = 1; g.inv = 0; g.fallPeak = y;
  g.camX = Math.max(0, Math.min(g.W - VW, x - VW * 0.35));
  g.camY = Math.max(0, Math.min(g.H - VH, y - VH * 0.6));
  for (const e of g.ents) {
    if (e.k >= BEETLE) { e.x = e.bx; e.y = e.by; e.vx = 0; e.vy = 0; e.on = 1; e.st = 0; e.dir = -1; e.awake = 0; }
  }
  g.parts = [];
  g.pops = [];
  g.combo = 0;
}

// MARK: Tiles

function tileAt(g: Game, tx: number, ty: number): string {
  "worklet";
  if (ty < 0 || ty >= g.nrows) return ".";
  if (tx < 0 || tx >= g.cols) return "#";
  return g.rows[ty][tx];
}

function isSolid(c: string): boolean {
  "worklet";
  return c === "#" || c === "=" || c === "X";
}

// MARK: Effects

function sfx(g: Game, kind: string, n: number): void {
  "worklet";
  if (g.mute || g.demo) return;
  if (kind === "jump") playSfx({ wave: "square", from: 250, to: 640, duration: 0.13, duty: 0.25, volume: 0.32 });
  else if (kind === "seed") {
    const notes = ["E6", "F#6", "G#6", "A6", "B6", "C#7", "D#7", "E7"];
    playSfx({ wave: "pulse", from: notes[Math.min(n, notes.length - 1)], arpeggio: [0, 7], arpeggioRate: 0.045, duration: 0.11, volume: 0.28 });
  } else if (kind === "stomp") {
    playSfx({ wave: "square", from: 620, to: 110, duration: 0.11, volume: 0.4 });
    playSfx({ wave: "noise", from: 900, to: 120, duration: 0.09, volume: 0.25 });
  } else if (kind === "bonk") playSfx({ wave: "square", from: 160, to: 70, duration: 0.07, volume: 0.25 });
  else if (kind === "land") playSfx({ wave: "noise", from: 300, to: 60, duration: 0.06, volume: 0.18 });
  else if (kind === "check") playSfx({ wave: "pulse", from: "C5", arpeggio: [0, 4, 7, 12], arpeggioRate: 0.05, duration: 0.32, volume: 0.32 });
  else if (kind === "blip") playSfx({ wave: "pulse", from: "C6", duration: 0.03, volume: 0.16 });
  else if (kind === "die") {
    playSound("hurt", { volume: 0.7 });
    playNotes([
      { note: "B4", time: 0.35, duration: 0.12 }, { note: "F5", time: 0.47, duration: 0.12 }, { note: "F5", time: 0.62, duration: 0.1 },
      { note: "F5", time: 0.72, duration: 0.1 }, { note: "E5", time: 0.84, duration: 0.12 }, { note: "D5", time: 0.96, duration: 0.12 },
      { note: "C5", time: 1.08, duration: 0.4 },
      { note: "G2", time: 0.35, duration: 0.3, instrument: "triangle" }, { note: "C2", time: 1.08, duration: 0.4, instrument: "triangle" },
    ], { instrument: "square", volume: 0.35 });
  } else if (kind === "clear") {
    playNotes([
      { note: "G4", time: 0, duration: 0.09 }, { note: "C5", time: 0.09, duration: 0.09 }, { note: "E5", time: 0.18, duration: 0.09 },
      { note: "G5", time: 0.27, duration: 0.09 }, { note: "C6", time: 0.36, duration: 0.09 }, { note: "E6", time: 0.45, duration: 0.24 },
      { note: "C6", time: 0.69, duration: 0.24 }, { note: "D6", time: 0.98, duration: 0.12 }, { note: "E6", time: 1.1, duration: 0.12 },
      { note: "G6", time: 1.22, duration: 0.6 },
      { note: "C3", time: 0, duration: 0.3, instrument: "triangle" }, { note: "G3", time: 0.36, duration: 0.3, instrument: "triangle" },
      { note: "A3", time: 0.69, duration: 0.25, instrument: "triangle" }, { note: "C4", time: 1.22, duration: 0.6, instrument: "triangle" },
    ], { instrument: "pulse", volume: 0.4 });
  } else if (kind === "over") {
    playNotes([
      { note: "C5", time: 0, duration: 0.25 }, { note: "G4", time: 0.3, duration: 0.25 }, { note: "E4", time: 0.6, duration: 0.3 },
      { note: "A4", time: 0.95, duration: 0.18 }, { note: "B4", time: 1.13, duration: 0.18 }, { note: "A4", time: 1.31, duration: 0.18 },
      { note: "G#4", time: 1.5, duration: 0.2 }, { note: "A#4", time: 1.7, duration: 0.2 }, { note: "G#4", time: 1.9, duration: 0.2 },
      { note: "G4", time: 2.1, duration: 0.15 }, { note: "F4", time: 2.25, duration: 0.15 }, { note: "G4", time: 2.4, duration: 0.8 },
    ], { instrument: "square", volume: 0.3 });
  } else if (kind === "spring") playSound("spring", { volume: 0.6 });
  else if (kind === "life") playSound("powerUp", { volume: 0.5 });
  else if (kind === "flower") playSfx({ wave: "triangle", from: "C5", to: "C7", duration: 0.5, vibrato: 0.6, vibratoRate: 14, volume: 0.4 });
}

function burst(g: Game, x: number, y: number, n: number, colors: ColorValue[], speed: number, up: number, grav: number, size: number): void {
  "worklet";
  for (let i = 0; i < n; i++) {
    if (g.parts.length > 140) g.parts.shift();
    const a = Math.random() * Math.PI * 2, s = speed * (0.35 + Math.random() * 0.65);
    const life = 0.35 + Math.random() * 0.45;
    g.parts.push({ x, y, vx: Math.cos(a) * s, vy: Math.sin(a) * s - up, life, max: life, c: colors[i % colors.length], s: size, g: grav });
  }
}

function dust(g: Game, x: number, y: number, n: number, dir: number): void {
  "worklet";
  for (let i = 0; i < n; i++) {
    if (g.parts.length > 140) g.parts.shift();
    const life = 0.22 + Math.random() * 0.2;
    g.parts.push({ x: x + rnd(-3, 3), y: y - rnd(0, 2), vx: (dir === 0 ? rnd(-30, 30) : -dir * rnd(10, 40)), vy: -rnd(5, 25), life, max: life,
      c: g.theme === 1 ? "#8d8aa8" : "#fff3d6", s: 1, g: 40 });
  }
}

function pop(g: Game, x: number, y: number, text: string, c: ColorValue): void {
  "worklet";
  if (g.pops.length > 6) g.pops.shift();
  const w = text.length * 6;
  g.pops.push({ x: Math.max(g.camX + 2 + w / 2 - 4, Math.min(g.camX + VW - 2 - w / 2 - 4, x)), y, t: 0, text, c });
}

// MARK: The step

/** One 1/60 s step. `ix` −1…1 and `jump` come from the pad (or the bot in the attract mode). */
export function step(g: Game, dt: number, padX: number, padY: number, padA: boolean): void {
  "worklet";
  g.t += dt;
  g.pt += dt;
  // Effects that run even through hit-stop.
  g.shake = Math.max(0, g.shake - dt * 18);
  g.flash = Math.max(0, g.flash - dt * 3);
  for (let i = g.pops.length - 1; i >= 0; i--) {
    const p = g.pops[i];
    p.t += dt;
    p.y -= dt * (p.t < 0.3 ? 40 : 8);
    if (p.t > 1.1) g.pops.splice(i, 1);
  }
  if (g.freeze > 0) { g.freeze -= dt; return; }
  for (let i = g.parts.length - 1; i >= 0; i--) {
    const p = g.parts[i];
    p.life -= dt;
    if (p.life <= 0) { g.parts.splice(i, 1); continue; }
    p.vy += p.g * dt;
    p.x += p.vx * dt;
    p.y += p.vy * dt;
  }
  for (const e of g.ents) e.t += dt;

  let ix = Math.abs(padX) > 0.3 ? Math.sign(padX) : 0;
  let jump = padA || padY < -0.55;
  if (g.demo) {
    const b = botInput(g, dt);
    ix = b.x;
    jump = b.jump;
  }

  if (g.phase === INTRO) {
    // The title card, then the curtain opens.
    if (g.demo || g.pt > 1.9) { g.wipe = Math.max(0, g.wipe - dt * 2.6); }
    if (g.pt > 1.9 && !g.demo && g.wipe < 1 && g.pt - dt <= 1.9) g.ev.push({ t: "song", v: ["meadow", "hollow", "canopy"][g.theme] });
    if ((g.demo && g.wipe <= 0) || g.pt > 2.3) { g.phase = PLAY; g.pt = 0; }
    updateCamera(g, dt, true);
    return;
  }
  if (g.phase === PLAY) {
    hero(g, dt, ix, jump);
    things(g, dt);
    if (!g.demo) {
      const before = Math.ceil(g.time);
      g.time = Math.max(0, g.time - dt);
      if (g.time <= 0) die(g, "TIME UP");
      else if (Math.ceil(g.time) !== before && g.time < 20) sfx(g, "blip", 0);
    } else if (g.pt > 45 || g.hx >= g.W - 40) {
      demoRestart(g);
    }
    if (g.wipe > 0) g.wipe = Math.max(0, g.wipe - dt * 2.6);
    updateCamera(g, dt, false);
    return;
  }
  if (g.phase === DYING) {
    // Pip pops up and falls off the screen.
    if (g.pt > 0.35) {
      g.hvy = Math.min(g.hvy + GRAV * 0.8 * dt, 400);
      g.hy += g.hvy * dt;
    }
    things(g, dt);
    if (g.pt > 1.7) g.wipe = Math.min(1, g.wipe + dt * 3);
    if (g.pt > 2.2) {
      if (g.demo) { demoRestart(g); return; }
      g.lives -= 1;
      if (g.lives <= 0) {
        g.phase = OVER; g.pt = 0; g.wipe = 0;
        sfx(g, "over", 0);
        g.ev.push({ t: "over", score: g.score, win: false, stage: g.stage });
      } else {
        placeHero(g, g.cpX, g.cpY);
        g.inv = 1.6;
        g.time = Math.max(g.time, 60);
        g.phase = INTRO; g.pt = 0; g.wipe = 1;
      }
    }
    return;
  }
  if (g.phase === CLEAR) {
    clearStep(g, dt);
    return;
  }
  if (g.phase === OVER || g.phase === WIN) {
    things(g, dt);
    if (g.phase === WIN && Math.random() < 0.12) {
      burst(g, g.camX + rnd(20, VW - 20), g.camY + rnd(30, 90), 14, ["#ffd447", "#f59cbf", "#a9e060", "#86cdf2", "#ffffff"], 70, 10, 60, 1);
    }
  }
}

function demoRestart(g: Game): void {
  "worklet";
  const fresh = newGame(true, g.mute);
  for (const k in fresh) (g as any)[k] = (fresh as any)[k];
  g.wipe = 1;
}

/** Pip: run, jump, land; tiles; falling out of the world. */
function hero(g: Game, dt: number, ix: number, jump: boolean): void {
  "worklet";
  const pressed = jump && !g.wasJump;
  g.wasJump = jump;
  const target = ix * RUN;
  const accel = g.ground ? (ix !== 0 ? (Math.sign(ix) !== Math.sign(g.hvx) && g.hvx !== 0 ? ACCEL_STOP * 1.4 : ACCEL_GROUND) : ACCEL_STOP) : ACCEL_AIR;
  if (g.hvx < target) g.hvx = Math.min(target, g.hvx + accel * dt);
  else if (g.hvx > target) g.hvx = Math.max(target, g.hvx - accel * dt);
  if (ix !== 0) g.face = ix;

  if (g.ground) g.coyote = COYOTE; else g.coyote -= dt;
  if (pressed) g.buf = BUFFER; else g.buf -= dt;
  if (g.buf > 0 && g.coyote > 0) {
    g.hvy = -JUMP;
    g.buf = 0; g.coyote = 0; g.ground = false; g.rising = true; g.springy = false;
    g.sx = 0.72; g.sy = 1.3;
    sfx(g, "jump", 0);
    dust(g, g.hx + g.hw / 2, g.hy + g.hh, 4, 0);
  }
  if (g.rising && !jump && g.hvy < -40 && !g.springy) { g.hvy *= 0.45; g.rising = false; }
  if (g.hvy >= 0) { g.rising = false; g.springy = false; }
  let grav = (g.hvy < 0 && (jump || g.springy)) ? GRAV_HOLD : GRAV;
  if (Math.abs(g.hvy) < 35 && jump) grav *= 0.55; // a little hang at the top
  g.hvy = Math.min(g.hvy + grav * dt, MAX_FALL);

  // Horizontal.
  g.hx += g.hvx * dt;
  const top = Math.floor(g.hy / T), bot = Math.floor((g.hy + g.hh - 0.01) / T);
  if (g.hvx > 0) {
    const tx = Math.floor((g.hx + g.hw - 0.01) / T);
    for (let ty = top; ty <= bot; ty++) if (isSolid(tileAt(g, tx, ty))) { g.hx = tx * T - g.hw; g.hvx = 0; break; }
  } else if (g.hvx < 0) {
    const tx = Math.floor(g.hx / T);
    for (let ty = top; ty <= bot; ty++) if (isSolid(tileAt(g, tx, ty))) { g.hx = (tx + 1) * T; g.hvx = 0; break; }
  }
  g.hx = Math.max(0, Math.min(g.W - g.hw, g.hx));

  // Vertical.
  const prevBottom = g.hy + g.hh;
  const wasGround = g.ground;
  const fallSpeed = g.hvy;
  g.hy += g.hvy * dt;
  g.ground = false;
  const l = Math.floor(g.hx / T), r = Math.floor((g.hx + g.hw - 0.01) / T);
  if (g.hvy >= 0) {
    const ty = Math.floor((g.hy + g.hh) / T);
    for (let tx = l; tx <= r; tx++) {
      const c = tileAt(g, tx, ty);
      if (isSolid(c) || (c === "-" && prevBottom <= ty * T + 0.5)) {
        g.hy = ty * T - g.hh; g.hvy = 0; g.ground = true;
        break;
      }
    }
  } else {
    const ty = Math.floor(g.hy / T);
    for (let tx = l; tx <= r; tx++) {
      if (isSolid(tileAt(g, tx, ty))) {
        g.hy = (ty + 1) * T; g.hvy = 0; g.rising = false; g.springy = false;
        sfx(g, "bonk", 0);
        g.sx = 1.2; g.sy = 0.85;
        break;
      }
    }
  }
  if (!g.ground && g.hvy < 0) g.fallPeak = Math.min(g.fallPeak, g.hy);
  if (!g.ground && wasGround) g.fallPeak = g.hy;
  if (g.ground && !wasGround) {
    // Landing: squash, dust, and the stomp combo ends.
    const drop = g.hy - g.fallPeak;
    g.sx = fallSpeed > 150 ? 1.35 : 1.18; g.sy = fallSpeed > 150 ? 0.7 : 0.85;
    if (fallSpeed > 120) { dust(g, g.hx + g.hw / 2, g.hy + g.hh, drop > 40 ? 6 : 3, 0); sfx(g, "land", 0); }
    g.combo = 0;
    g.fallPeak = g.hy;
  }
  if (g.ground && Math.abs(g.hvx) > 20) {
    g.runT += dt * (Math.abs(g.hvx) / RUN);
    // A puff of dust when turning around sharply.
    if (ix !== 0 && Math.sign(ix) !== Math.sign(g.hvx) && Math.random() < 0.4) dust(g, g.hx + g.hw / 2, g.hy + g.hh, 1, -ix);
  } else if (g.ground) g.runT = 0;
  g.sx += (1 - g.sx) * Math.min(1, dt * 12);
  g.sy += (1 - g.sy) * Math.min(1, dt * 12);
  if (g.inv > 0) g.inv -= dt;

  // Thorns and the void.
  for (let ty = Math.floor(g.hy / T); ty <= Math.floor((g.hy + g.hh - 0.01) / T); ty++) {
    for (let tx = l; tx <= r; tx++) {
      if (tileAt(g, tx, ty) === "^" && g.hy + g.hh > ty * T + 3) { die(g, ""); return; }
    }
  }
  if (g.hy > g.H + 4) die(g, "");
}

function overlaps(g: Game, e: Ent, pad: number): boolean {
  "worklet";
  return g.hx + pad < e.x + e.w && g.hx + g.hw - pad > e.x && g.hy + pad < e.y + e.h && g.hy + g.hh - pad > e.y;
}

/** Everything else in the stage: pickups, springs, the checkpoint, the goal, enemies. */
function things(g: Game, dt: number): void {
  "worklet";
  const alive = g.phase === PLAY;
  if (g.chainT > 0) g.chainT -= dt; else g.chain = 0;
  for (const e of g.ents) {
    if (!e.on) continue;
    const near = e.x > g.camX - 48 && e.x < g.camX + VW + 6;
    if (e.k >= BEETLE) {
      if (!e.awake && near) e.awake = 1;
      if (!e.awake) continue;
      if (e.st === 1) {
        // Stomped: lies flat, then vanishes in a puff.
        if (e.t > 0.5) { e.on = 0; burst(g, e.x + e.w / 2, e.y + e.h - 2, 6, ["#fff3d6", "#8b79b9"], 30, 10, 0, 1); }
        continue;
      }
      if (e.st === 2) {
        // Knocked off: tumbles out of the world.
        e.vy += GRAV * dt; e.y += e.vy * dt; e.x += e.vx * dt;
        if (e.y > g.H + 20) e.on = 0;
        continue;
      }
      if (e.k === MOTH) {
        const ph = e.t * 1.25;
        const nx = e.bx + Math.sin(ph) * 26;
        e.dir = Math.cos(ph) >= 0 ? 1 : -1;
        e.x = nx;
        e.y = e.by + Math.sin(ph * 2) * 9;
      } else {
        walker(g, e, dt, e.k === BEETLE ? 17 : 22);
      }
      if (alive && g.inv <= 0 && overlaps(g, e, 1)) {
        const fromAbove = g.hvy > 20 && g.hy + g.hh - g.hvy * dt <= e.y + 5;
        if (fromAbove && e.k !== THISTLE) stomp(g, e);
        else { die(g, ""); return; }
      }
      continue;
    }
    if (!alive) continue;
    if (e.k === SEED) {
      if (overlaps(g, e, -1)) {
        e.on = 0;
        g.seeds += 1;
        g.score += 10;
        g.chain = g.chainT > 0 ? g.chain + 1 : 0;
        g.chainT = 0.6;
        sfx(g, "seed", g.chain);
        burst(g, e.x + 3, e.y + 4, 7, ["#ffd447", "#ffffff", "#f28a2e"], 46, 12, 40, 1);
        if (g.seeds % 50 === 0) { g.lives += 1; sfx(g, "life", 0); pop(g, e.x, e.y - 4, "1UP", "#a9e060"); }
      }
    } else if (e.k === HEART) {
      if (overlaps(g, e, 0)) {
        e.on = 0;
        g.lives += 1;
        g.score += 500;
        sfx(g, "life", 0);
        if (!g.demo) haptic("success");
        pop(g, e.x - 2, e.y - 4, "1UP", "#a9e060");
        burst(g, e.x + 4, e.y + 3, 14, ["#d8433d", "#f59cbf", "#ffffff"], 60, 20, 30, 1);
      }
    } else if (e.k === SPRING) {
      if (e.st > 0) e.st -= dt;
      if (g.hvy >= 0 && g.hx + g.hw > e.x + 1 && g.hx < e.x + e.w - 1 && g.hy + g.hh >= e.y && g.hy + g.hh - g.hvy * dt <= e.y + e.h + 2) {
        g.hy = e.y - g.hh;
        g.hvy = -SPRING_V;
        g.ground = false; g.rising = true; g.springy = true; g.coyote = 0;
        g.sx = 0.65; g.sy = 1.4;
        e.st = 0.25;
        g.combo = 0;
        sfx(g, "spring", 0);
        burst(g, e.x + 4, e.y, 6, ["#fff3d6", "#d8433d"], 50, 30, 80, 1);
      }
    } else if (e.k === STAKE) {
      if (e.st === 0 && g.hx + g.hw > e.x && g.hx < e.x + e.w + 2) {
        e.st = 1;
        g.cpX = e.x; g.cpY = e.y + e.h - g.hh;
        sfx(g, "check", 0);
        pop(g, e.x - 10, e.y - 6, "CHECKPOINT", "#a9e060");
        burst(g, e.x + 5, e.y + 3, 12, ["#4fae55", "#a9e060", "#ffffff"], 50, 30, 40, 1);
      }
    } else if (e.k === BLOOM) {
      if (e.st === 0 && g.hx + g.hw > e.x + 3 && g.hx < e.x + e.w - 3 && g.hy + g.hh > e.y + 6) {
        e.st = 1; e.t = 0;
        g.phase = CLEAR; g.pt = 0;
        g.tally = Math.ceil(g.time); g.tallyT = 0;
        g.hvx = 0;
        if (!g.demo) { g.ev.push({ t: "song", v: null }); haptic("success"); }
        sfx(g, "flower", 0);
        g.flash = 0.6; g.flashC = "#fff3d6";
        g.shake = 3;
        burst(g, e.x + 8, e.y + 6, 36, ["#f59cbf", "#ffd447", "#ffffff", "#a9e060"], 95, 40, 70, 1);
      }
    }
  }
}

/** A beetle or thistle: walks, turns at walls, edges and thorns, falls if the ground goes. */
function walker(g: Game, e: Ent, dt: number, speed: number): void {
  "worklet";
  e.vx = e.dir * speed;
  const nx = e.x + e.vx * dt;
  const front = e.dir > 0 ? nx + e.w : nx;
  const ftx = Math.floor(front / T);
  const midTy = Math.floor((e.y + e.h - 2) / T);
  const footTy = Math.floor((e.y + e.h + 1) / T);
  const mc = tileAt(g, ftx, midTy);
  const wall = isSolid(mc) || mc === "^" || mc === "|";
  const fc = tileAt(g, ftx, footTy);
  const ledge = !isSolid(fc) && fc !== "-";
  const c1 = tileAt(g, Math.floor((e.x + 2) / T), footTy), c2 = tileAt(g, Math.floor((e.x + e.w - 2) / T), footTy);
  const grounded = isSolid(c1) || isSolid(c2) || c1 === "-" || c2 === "-";
  if (!grounded) {
    e.vy = Math.min(e.vy + GRAV * dt, MAX_FALL);
    e.y += e.vy * dt;
    const ty = Math.floor((e.y + e.h) / T);
    const c = tileAt(g, Math.floor((e.x + e.w / 2) / T), ty);
    if (isSolid(c) || c === "-") { e.y = ty * T - e.h; e.vy = 0; }
    if (e.y > g.H + 20) e.on = 0;
    return;
  }
  if (wall || ledge) { e.dir = -e.dir; return; }
  e.x = nx;
}

function stomp(g: Game, e: Ent): void {
  "worklet";
  g.combo += 1;
  const points = [100, 200, 400, 800, 1000][Math.min(g.combo - 1, 4)];
  g.score += points;
  g.hy = e.y - g.hh;
  g.hvy = -(g.wasJump ? STOMP_V_HELD : STOMP_V);
  g.rising = true; g.springy = g.wasJump;
  g.sx = 1.3; g.sy = 0.75;
  g.freeze = 0.06;
  g.shake = 2.5;
  if (e.k === MOTH) { e.st = 2; e.vy = -60; e.vx = g.face * 30; }
  else { e.st = 1; e.t = 0; }
  pop(g, e.x - 2, e.y - 6, g.combo >= 5 ? "1UP" : String(points), g.combo >= 3 ? "#f59cbf" : "#ffffff");
  if (g.combo >= 5) { g.lives += 1; sfx(g, "life", 0); }
  sfx(g, "stomp", 0);
  if (!g.demo) haptic("light");
  burst(g, e.x + e.w / 2, e.y + 2, 10, ["#ffffff", "#ffd447", "#8b79b9"], 70, 20, 50, 1);
}

function die(g: Game, why: string): void {
  "worklet";
  if (g.phase !== PLAY) return;
  g.phase = DYING; g.pt = 0;
  g.hvy = -230; g.hvx = 0;
  g.freeze = 0.22;
  g.shake = 5;
  g.flash = 0.7; g.flashC = "#d8433d";
  if (why) pop(g, g.hx - 14, g.hy - 8, why, "#ffd447");
  burst(g, g.hx + g.hw / 2, g.hy + g.hh / 2, 18, ["#f28a2e", "#ffd447", "#4fae55", "#ffffff"], 90, 20, 120, 1);
  if (!g.demo) { g.ev.push({ t: "song", v: null }); haptic("heavy"); }
  sfx(g, "die", 0);
}

/** The stage-clear moment: Pip cheers, the flower blooms, the clock counts into the score, then the next stage. */
function clearStep(g: Game, dt: number): void {
  "worklet";
  things(g, dt);
  // Pip hops for joy.
  g.hvy = Math.min(g.hvy + GRAV * dt, MAX_FALL);
  g.hy += g.hvy * dt;
  const ty = Math.floor((g.hy + g.hh) / T);
  const c = tileAt(g, Math.floor((g.hx + g.hw / 2) / T), ty);
  if (g.hvy >= 0 && (isSolid(c) || c === "-")) {
    g.hy = ty * T - g.hh; g.hvy = 0;
    if (g.pt > 0.5 && g.pt < 2.6) { g.hvy = -150; g.sx = 0.8; g.sy = 1.2; }
  }
  g.sx += (1 - g.sx) * Math.min(1, dt * 12);
  g.sy += (1 - g.sy) * Math.min(1, dt * 12);
  if (g.pt > 0.2 && g.pt - dt <= 0.2) sfx(g, "clear", 0);
  if (g.pt > 0.15 && Math.random() < 0.18) {
    const e = g.ents.find((x) => x.k === BLOOM);
    if (e) burst(g, e.x + 8, e.y + 6, 3, ["#f59cbf", "#ffd447", "#ffffff"], 50, 30, 20, 1);
  }
  // The clock counts into the score.
  if (g.pt > 1.8 && g.tally > 0) {
    g.tallyT += dt;
    while (g.tallyT > 0.018 && g.tally > 0) {
      g.tallyT -= 0.018;
      g.tally -= 1;
      g.time = g.tally;
      g.score += 10;
      if (g.tally % 3 === 0) sfx(g, "blip", 0);
    }
    if (g.tally === 0) g.pt = Math.min(g.pt, 4.2);
  }
  updateCamera(g, dt, false);
  const done = g.tally === 0 && g.pt > 4.4;
  if (done) g.wipe = Math.min(1, g.wipe + dt * 2.6);
  if (done && g.wipe >= 1) {
    if (g.demo) { demoRestart(g); return; }
    if (g.stage + 1 >= STAGES.length) {
      g.phase = WIN; g.pt = 0; g.wipe = 0;
      g.score += g.lives * 1000;
      g.ev.push({ t: "over", score: g.score, win: true, stage: g.stage });
      g.ev.push({ t: "song", v: "win" });
      return;
    }
    loadStage(g, g.stage + 1);
    g.phase = INTRO; g.pt = 0; g.wipe = 1;
  }
}

function updateCamera(g: Game, dt: number, snap: boolean): void {
  "worklet";
  const look = g.face * 14;
  const tx = Math.max(0, Math.min(g.W - VW, g.hx + g.hw / 2 - VW / 2 + look));
  const ty = Math.max(0, Math.min(g.H - VH, g.hy - VH * 0.55));
  if (snap) { g.camX = tx; g.camY = ty; return; }
  g.camX += (tx - g.camX) * Math.min(1, dt * 5);
  g.camY += (ty - g.camY) * Math.min(1, dt * 4);
}

// MARK: The attract-mode bot

/** Plays the demo: runs right, jumps at walls, gaps, thorns and enemies, holds the jump for height. */
function botInput(g: Game, dt: number): { x: number; jump: boolean } {
  "worklet";
  const b = g.bot;
  if (g.phase !== PLAY) return { x: 0, jump: false };
  if (b.wait > 0) { b.wait -= dt; return { x: 0, jump: false }; }
  const footTy = Math.floor((g.hy + g.hh - 1) / T);
  const front = g.hx + g.hw;
  let want = false, hop = false;
  if (g.ground) {
    // A wall ahead.
    const wx = Math.floor((front + 5) / T);
    if (isSolid(tileAt(g, wx, footTy)) || isSolid(tileAt(g, wx, footTy - 1))) want = true;
    // A gap ahead.
    const gx = Math.floor((front + 3) / T);
    const below = tileAt(g, gx, footTy + 1);
    if (!isSolid(below) && below !== "-") {
      // Jump a pit; just walk off a ledge with ground a little way down.
      let floor = false;
      for (let d = 2; d <= 7; d++) {
        const c = tileAt(g, gx, footTy + d);
        if (c === "^") break;
        if (isSolid(c) || c === "-") { floor = true; break; }
      }
      if (!floor) want = true;
    }
    // Thorns ahead.
    for (let d = 2; d <= 14; d += 4) if (tileAt(g, Math.floor((front + d) / T), footTy) === "^") want = true;
    // Enemies ahead.
    for (const e of g.ents) {
      if (!e.on || e.k < BEETLE || e.st !== 0) continue;
      const dx = e.x - front;
      if (e.k === MOTH) {
        // Only when it flies low enough to bump into.
        if (dx > -4 && dx < 26 && e.y + e.h > g.hy - 2) want = true;
      } else if (e.k === BEETLE && dx > -4 && dx < 34 && Math.abs(e.y + e.h - (g.hy + g.hh)) < 12) {
        // Beetles: a hop timed to come down on them.
        if (e.dir < 0 && dx > 12 && dx < 26) hop = true;
        else if (dx < 20) want = true;
      } else if (dx > -4 && dx < 22 && Math.abs(e.y + e.h - (g.hy + g.hh)) < 12) want = true;
    }
    // Things worth grabbing just above.
    for (const e of g.ents) {
      if (e.on && e.k === SEED && e.x - front > 0 && e.x - front < 12 && g.hy - e.y > 6 && g.hy - e.y < 36) want = true;
    }
  }
  if (want && g.ground) b.hold = 0.42;
  else if (hop && g.ground) b.hold = 0.12;
  if (b.hold > 0) b.hold -= dt;
  // Stuck against something: back up a little and try again.
  if (Math.abs(g.hx - b.lastX) < 0.2 && g.ground) b.stuck += dt; else b.stuck = 0;
  b.lastX = g.hx;
  if (b.stuck > 0.6) { b.stuck = 0; b.wait = 0.25; }
  return { x: 1, jump: b.hold > 0 };
}
