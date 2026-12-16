// The game step (a worklet run 60 times a second by the canvas): input,
// the ball, the juice, and events for React in g.out.
import type { Gamepad, ColorValue } from "swiftjsx";
import {
  stepBall, launch, BALL_R, HOLE_R,
  EV_WALL, EV_BUMP, EV_SPLASH, EV_SINK, EV_BOOST, EV_WARP, EV_STOP, EV_SAND, EV_LIP,
  type Level,
} from "./physics";
import { SCRAPS, INK, WATER, RED, ORANGE, PURPLE, SAND, type Particle, type Splat } from "./draw";
import { sfxPutt, sfxWall, sfxBump, sfxSplash, sfxBoost, sfxWarp, sfxSand, sfxLip, sfxSink, sfxOut } from "./sound";

export const MODE_IDLE = 0;
export const MODE_ROLL = 1;
export const MODE_SINK = 2;
export const MODE_DONE = 3;
export const MODE_SPLASH = 4;
export const MODE_OUT = 5;

// Events for React (g.out, flat: type, a, b).
export const OUT_SHOT = 1;
export const OUT_SUNK = 2;
export const OUT_PENALTY = 3;
export const OUT_NOINK = 4;
export const OUT_POP = 5; // a word near (a, b): which word in `c`

export const WORD_BOING = 0;
export const WORD_SPLASH = 1;
export const WORD_ZOOM = 2;
export const WORD_WHOOSH = 3;
export const WORD_LIP = 4;
export const WORD_THUD = 5;

/** What React tells the game (written on the JS thread only). */
export type Control = {
  n: number;
  level: Level | null;
  attract: Level[];
  muted: boolean;
  top: number;
  bottom: number;
};

export type Game = {
  n: number;
  L: Level | null;
  attract: Level[];
  attractI: number;
  muted: boolean;
  // ball
  bx: number; by: number; vx: number; vy: number;
  time: number; rolling: boolean; inSand: boolean; inBoost: number; portalLock: number; lipped: boolean;
  bumpT: number[]; ev: number[];
  mode: number; modeT: number;
  strokes: number; ink: number;
  restX: number; restY: number;
  // aim
  aimOn: boolean; aimA: number; aimP: number;
  dragOn: boolean; dragX: number; dragY: number; shoot: boolean;
  kbOn: boolean; prevA: boolean;
  // juice
  page: number;
  sq: number; sqA: number; shake: number; freeze: number; scale: number;
  lookX: number; lookY: number; blink: number;
  trail: number[]; parts: Particle[]; splats: Splat[];
  idleT: number; demoI: number;
  // layout (eased toward the control's margins), and the view transform draw computed
  top: number; bottom: number;
  vs: number; vx0: number; vy0: number;
  out: number[];
};

export function newGame(): Game {
  return {
    n: -1, L: null, attract: [], attractI: 0, muted: false,
    bx: 0, by: 0, vx: 0, vy: 0, time: 0, rolling: false, inSand: false, inBoost: -1, portalLock: -1, lipped: false,
    bumpT: [], ev: [],
    mode: MODE_IDLE, modeT: 0, strokes: 0, ink: 3, restX: 0, restY: 0,
    aimOn: false, aimA: -Math.PI / 2, aimP: 0, dragOn: false, dragX: 0, dragY: 0, shoot: false, kbOn: false, prevA: false,
    page: 1, sq: 0, sqA: 0, shake: 0, freeze: 0, scale: 1, lookX: 0, lookY: 0, blink: 0,
    trail: [], parts: [], splats: [], idleT: 0, demoI: 0,
    top: 150, bottom: 200, vs: 1, vx0: 0, vy0: 0, out: [],
  };
}

export function loadLevel(g: Game, L: Level) {
  "worklet";
  g.L = L;
  g.bx = L.ball[0]; g.by = L.ball[1]; g.vx = 0; g.vy = 0;
  g.restX = g.bx; g.restY = g.by;
  g.time = 0; g.rolling = false; g.inSand = false; g.inBoost = -1; g.portalLock = -1; g.lipped = false;
  g.bumpT = L.bumpers.map(() => 0);
  g.mode = MODE_IDLE; g.modeT = 0;
  g.strokes = 0; g.ink = L.par + 2;
  g.aimOn = false; g.aimP = 0; g.dragOn = false; g.shoot = false; g.kbOn = false;
  g.aimA = Math.atan2(L.hole[1] - L.ball[1], L.hole[0] - L.ball[0]);
  g.sq = 0; g.shake = 0; g.freeze = 0; g.scale = 0; g.page = 1;
  g.trail = []; g.splats = []; g.idleT = 0; g.demoI = 0;
}

function spawn(g: Game, k: number, x: number, y: number, vx: number, vy: number, life: number, r: number, c: ColorValue) {
  "worklet";
  if (g.parts.length > 140) g.parts.shift();
  g.parts.push({ k, x, y, vx, vy, life, max: life, r, rot: Math.random() * 6.28, vr: (Math.random() - 0.5) * 14, c });
}

function inkBurst(g: Game, x: number, y: number, dirX: number, dirY: number, n: number, color: ColorValue) {
  "worklet";
  for (let i = 0; i < n; i++) {
    const a = Math.atan2(dirY, dirX) + (Math.random() - 0.5) * 1.8;
    const s = 60 + Math.random() * 160;
    spawn(g, 0, x, y, Math.cos(a) * s, Math.sin(a) * s, 0.35 + Math.random() * 0.35, 1.2 + Math.random() * 2.2, color);
  }
}

export function confetti(g: Game, x: number, y: number, n: number) {
  "worklet";
  for (let i = 0; i < n; i++) {
    const a = -Math.PI / 2 + (Math.random() - 0.5) * 2.4;
    const s = 160 + Math.random() * 300;
    spawn(g, 1, x, y, Math.cos(a) * s, Math.sin(a) * s, 1.6 + Math.random() * 1.2, 3 + Math.random() * 3, SCRAPS[i % SCRAPS.length]);
  }
  for (let i = 0; i < 8; i++) {
    const a = Math.random() * 6.28;
    spawn(g, 3, x + Math.cos(a) * 20, y + Math.sin(a) * 20, Math.cos(a) * 40, Math.sin(a) * 40, 0.7, 5 + Math.random() * 3, INK);
  }
}

function pop(g: Game, word: number, x: number, y: number) {
  "worklet";
  g.out.push(OUT_POP, g.vx0 + x * g.vs, g.vy0 + y * g.vs, word);
}

function shoot(g: Game, angle: number, power: number) {
  "worklet";
  if (power < 0.04) return;
  g.restX = g.bx; g.restY = g.by;
  launch(g, angle, power);
  g.mode = MODE_ROLL;
  g.modeT = 0;
  g.strokes += 1;
  g.aimOn = false;
  g.aimP = 0;
  g.trail = [g.bx, g.by];
  g.sq = 0.5; g.sqA = angle;
  g.shake = Math.max(g.shake, power * 3);
  inkBurst(g, g.bx - Math.cos(angle) * BALL_R, g.by - Math.sin(angle) * BALL_R, -Math.cos(angle), -Math.sin(angle), 4 + Math.floor(power * 5), "#9aa0ab");
  if (!g.muted) sfxPutt(power);
  if (!g.attract.length) g.out.push(OUT_SHOT, g.strokes, 0, 0);
}

/** The attract mode: aims slowly, then putts the stored shots (or straight at the cup). */
function autopilot(g: Game, dt: number) {
  "worklet";
  const L = g.L!;
  if (g.mode === MODE_IDLE) {
    g.idleT += dt;
    let a = Math.atan2(L.hole[1] - g.by, L.hole[0] - g.bx), p = 0.55;
    if (g.demoI < L.demo.length) { a = L.demo[g.demoI][0]; p = L.demo[g.demoI][1]; }
    else {
      const d = Math.sqrt((L.hole[0] - g.bx) ** 2 + (L.hole[1] - g.by) ** 2);
      p = Math.min(1, 0.12 + d / 700);
    }
    if (g.idleT > 0.5) {
      const k = Math.min(1, (g.idleT - 0.5) / 0.9);
      const e = 1 - (1 - k) * (1 - k);
      g.aimOn = true;
      g.aimA = a;
      g.aimP = p * e;
    }
    if (g.idleT > 1.7) {
      g.demoI++;
      shoot(g, a, p);
    }
  }
  if ((g.mode === MODE_DONE && g.modeT > 1.6) || g.strokes > 6 || (g.mode === MODE_OUT && g.modeT > 1)) {
    g.attractI = (g.attractI + 1) % g.attract.length;
    loadLevel(g, g.attract[g.attractI]);
    g.splats = [];
  }
}

export function tick(g: Game, ctl: Control, pad: Gamepad, dt: number) {
  "worklet";
  // Commands from React.
  g.muted = ctl.muted;
  if (ctl.n !== g.n) {
    g.n = ctl.n;
    g.attract = ctl.attract;
    if (ctl.attract.length) { g.attractI = 0; loadLevel(g, ctl.attract[0]); }
    else if (ctl.level) loadLevel(g, ctl.level);
  }
  g.top += (ctl.top - g.top) * Math.min(1, dt * 7);
  g.bottom += (ctl.bottom - g.bottom) * Math.min(1, dt * 7);
  const L = g.L;
  if (!L) return;

  // Particles keep moving through a freeze? No: a freeze holds everything (hit-stop).
  g.page = Math.max(0, g.page - dt * 2.2);
  if (g.freeze > 0) { g.freeze -= dt; return; }

  g.modeT += dt;
  if (g.mode === MODE_SPLASH || g.mode === MODE_DONE) g.scale = 0;
  else if (g.mode !== MODE_SINK) g.scale += (1 - g.scale) * Math.min(1, dt * 12);

  // Input: touch drag (written by the canvas's drag worklet), or the pad / keyboard.
  if (g.attract.length) autopilot(g, dt);
  else if (g.mode === MODE_IDLE) {
    if (g.dragOn) {
      g.kbOn = false;
      const len = Math.sqrt(g.dragX * g.dragX + g.dragY * g.dragY);
      g.aimOn = len > 8;
      g.aimA = Math.atan2(-g.dragY, -g.dragX);
      g.aimP = Math.min(1, Math.max(0, (len - 8) / 115));
    }
    if (g.shoot) {
      g.shoot = false;
      if (g.aimOn) shoot(g, g.aimA, g.aimP);
      g.aimOn = false;
    }
    if (pad.x !== 0 || pad.y !== 0) {
      if (!g.kbOn) { g.kbOn = true; g.aimP = 0.5; }
      g.aimOn = true;
      g.aimA += pad.x * 1.6 * dt;
      g.aimP = Math.min(1, Math.max(0.05, g.aimP - pad.y * 0.7 * dt));
    }
    if (pad.a && !g.prevA) {
      if (!g.kbOn) { g.kbOn = true; g.aimOn = true; g.aimP = 0.5; }
      else shoot(g, g.aimA, g.aimP);
    }
  } else {
    g.shoot = false;
  }
  g.prevA = pad.a;

  // The ball.
  g.ev.length = 0;
  const wasRolling = g.rolling;
  stepBall(g, L, dt);
  if (g.rolling) {
    const n = g.trail.length;
    const dx = g.bx - g.trail[n - 2], dy = g.by - g.trail[n - 1];
    if (dx * dx + dy * dy > 36) { g.trail.push(g.bx, g.by); if (g.trail.length > 400) g.trail.splice(0, 2); }
    const sp = Math.sqrt(g.vx * g.vx + g.vy * g.vy);
    if (sp > 20) { g.lookX += (g.vx / sp - g.lookX) * 0.2; g.lookY += (g.vy / sp - g.lookY) * 0.2; }
  } else if (g.aimOn) {
    g.lookX += (Math.cos(g.aimA) - g.lookX) * 0.2; g.lookY += (Math.sin(g.aimA) - g.lookY) * 0.2;
  } else {
    // Idle: glance at the cup.
    const hx = L.hole[0] - g.bx, hy = L.hole[1] - g.by, hd = Math.sqrt(hx * hx + hy * hy) || 1;
    g.lookX += (hx / hd - g.lookX) * 0.05; g.lookY += (hy / hd - g.lookY) * 0.05;
  }
  void wasRolling;

  for (let i = 0; i < g.ev.length; i += 4) {
    const type = g.ev[i], x = g.ev[i + 1], y = g.ev[i + 2], s = g.ev[i + 3];
    if (type === EV_WALL) {
      g.sq = Math.min(0.7, s / 600);
      g.sqA = Math.atan2(g.vy, g.vx);
      const sp = Math.sqrt(g.vx * g.vx + g.vy * g.vy) || 1;
      inkBurst(g, x, y, g.vx / sp, g.vy / sp, Math.floor(2 + s / 80), INK);
      if (s > 330) {
        g.shake = Math.max(g.shake, s / 90);
        if (g.splats.length > 14) g.splats.shift();
        g.splats.push({ x: x - (g.vx / sp) * 6, y: y - (g.vy / sp) * 6, r: 2 + s / 260, seed: Math.floor(Math.random() * 100) });
        g.freeze = 0.035;
        if (s > 460) pop(g, WORD_THUD, x, y - 16);
      }
      if (!g.muted) sfxWall(s);
    } else if (type === EV_BUMP) {
      g.sq = 0.6;
      g.sqA = Math.atan2(g.vy, g.vx);
      g.shake = Math.max(g.shake, 4);
      g.freeze = 0.05;
      for (let k = 0; k < 2; k++) spawn(g, 2, L.bumpers[s][0], L.bumpers[s][1], 0, 0, 0.4 + k * 0.15, L.bumpers[s][2], RED);
      inkBurst(g, x, y, g.vx, g.vy, 5, RED);
      pop(g, WORD_BOING, L.bumpers[s][0], L.bumpers[s][1] - L.bumpers[s][2] - 14);
      if (!g.muted) sfxBump();
    } else if (type === EV_SPLASH) {
      g.mode = MODE_SPLASH;
      g.modeT = 0;
      g.scale = 0;
      g.shake = Math.max(g.shake, 5);
      for (let k = 0; k < 3; k++) spawn(g, 2, x, y, 0, 0, 0.5 + k * 0.2, 4 + k * 3, WATER);
      inkBurst(g, x, y, 0, -1, 14, WATER);
      pop(g, WORD_SPLASH, x, y - 20);
      if (!g.muted) sfxSplash();
    } else if (type === EV_SINK) {
      g.mode = MODE_SINK;
      g.modeT = 0;
      g.freeze = 0.09;
      g.shake = 3;
      if (!g.muted) sfxSink(g.strokes === 1);
    } else if (type === EV_BOOST) {
      g.sq = 0.4;
      g.sqA = (L.boosts[s][2] * Math.PI) / 180;
      inkBurst(g, x, y, -Math.cos(g.sqA), -Math.sin(g.sqA), 6, ORANGE);
      pop(g, WORD_ZOOM, x, y - 22);
      if (!g.muted) sfxBoost();
    } else if (type === EV_WARP) {
      for (let k = 0; k < 2; k++) spawn(g, 2, x, y, 0, 0, 0.5 + k * 0.2, 6 + k * 4, PURPLE);
      const p = L.portals[s];
      const ox = Math.abs(p[0] - x) < 1 ? p[2] : p[0], oy = Math.abs(p[0] - x) < 1 ? p[3] : p[1];
      for (let k = 0; k < 2; k++) spawn(g, 2, ox, oy, 0, 0, 0.5 + k * 0.2, 6 + k * 4, PURPLE);
      g.trail.push(NaN, NaN);
      pop(g, WORD_WHOOSH, ox, oy - 24);
      if (!g.muted) sfxWarp();
    } else if (type === EV_SAND) {
      inkBurst(g, x, y, -g.vx, -g.vy, 5, SAND);
      if (!g.muted) sfxSand();
    } else if (type === EV_LIP) {
      pop(g, WORD_LIP, x, y - 20);
      if (!g.muted) sfxLip();
    } else if (type === EV_STOP) {
      g.mode = MODE_IDLE;
      g.modeT = 0;
      g.idleT = 0;
      g.sq = 0.25; g.sqA = Math.PI / 2;
      if (g.strokes >= g.ink && !g.attract.length) {
        g.mode = MODE_OUT;
        if (!g.muted) sfxOut();
        g.out.push(OUT_NOINK, g.strokes, 0, 0);
      }
    }
  }

  // Splash: back to where it was hit from, a stroke more.
  if (g.mode === MODE_SPLASH && g.modeT > 0.9) {
    g.bx = g.restX; g.by = g.restY; g.vx = 0; g.vy = 0;
    g.strokes += 1;
    g.mode = MODE_IDLE; g.modeT = 0; g.idleT = 0;
    g.scale = 0;
    g.trail = [];
    if (!g.attract.length) {
      g.out.push(OUT_PENALTY, g.strokes, 0, 0);
      if (g.strokes >= g.ink) {
        g.mode = MODE_OUT;
        if (!g.muted) sfxOut();
        g.out.push(OUT_NOINK, g.strokes, 0, 0);
      }
    }
  }
  // Sinking: Dot swirls into the cup, then paper confetti.
  if (g.mode === MODE_SINK) {
    const k = Math.min(1, g.modeT / 0.4);
    g.bx += (L.hole[0] - g.bx) * 0.25;
    g.by += (L.hole[1] - g.by) * 0.25;
    g.scale = 1 - k;
    if (k >= 1) {
      g.mode = MODE_DONE;
      g.modeT = 0;
      g.shake = 6;
      confetti(g, L.hole[0], L.hole[1], g.strokes === 1 ? 70 : 44);
      if (!g.attract.length) g.out.push(OUT_SUNK, g.strokes, 0, 0);
    }
  }

  // Juice decays.
  g.sq *= Math.exp(-dt * 9);
  g.shake *= Math.exp(-dt * 10);
  if (g.shake < 0.05) g.shake = 0;
  g.blink -= dt;
  if (g.blink < -3 - Math.random() * 2) g.blink = 0.12;
  for (let i = 0; i < g.bumpT.length; i++) g.bumpT[i] = Math.max(0, g.bumpT[i] - dt * 4);

  // Particles.
  for (let i = g.parts.length - 1; i >= 0; i--) {
    const p = g.parts[i];
    p.life -= dt;
    if (p.life <= 0) { g.parts.splice(i, 1); continue; }
    if (p.k === 1) {
      p.vy += 520 * dt;
      p.vx *= Math.exp(-dt * 1.5);
      p.vy *= Math.exp(-dt * 2.2);
      p.x += (p.vx + Math.sin(p.life * 7 + p.rot) * 30) * dt;
      p.y += p.vy * dt;
      p.rot += p.vr * dt;
    } else {
      p.vx *= Math.exp(-dt * 7);
      p.vy *= Math.exp(-dt * 7);
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.rot += p.vr * dt * 0.3;
    }
  }
  void HOLE_R;
}
