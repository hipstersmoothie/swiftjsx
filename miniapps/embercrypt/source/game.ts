// Ember Crypt's simulation: everything here runs on the main thread as
// worklets, 60 fixed steps a second, mutating one game object in place.
// (No helper here calls itself or one that calls it back: worklets are
// shipped with the helpers they use, so cycles aren't allowed.)
import { playSfx, playSound, haptic } from "swiftjsx";
import { C, PILLARS, ARENA, type Hex } from "./art";

export type FoeType = "slime" | "gazer" | "brute" | "mite" | "bat";
export type Mode = "attract" | "play" | "dead" | "over";

export type Foe = {
  type: FoeType; x: number; y: number; vx: number; vy: number; hp: number; r: number;
  flash: number; t: number; cd: number; state: number; dir: number; ang: number; dx: number; dy: number; dead: boolean;
};
export type Particle = { x: number; y: number; vx: number; vy: number; life: number; max: number; c: Hex; s: number; drag: number };
export type Game = ReturnType<typeof newGame>;

export type Input = { x: number; y: number; aimX: number; aimY: number; aiming: boolean; a: boolean };

/** Sounds, as numbers (the same numbers are cached). */
export const SFX = {
  shot1: { wave: "pulse", from: 1500, to: 520, duration: 0.05, duty: 0.2, volume: 0.13 },
  shot2: { wave: "pulse", from: 1380, to: 480, duration: 0.05, duty: 0.2, volume: 0.13 },
  hit: { wave: "noise", from: 2600, to: 900, duration: 0.04, volume: 0.22 },
  kill: { wave: "noise", from: 1100, to: 70, duration: 0.22, crush: 5, volume: 0.45 },
  squish: { wave: "square", from: 420, to: 90, duration: 0.12, volume: 0.25, crush: 6 },
  charge: { wave: "triangle", from: 260, to: 1000, duration: 0.4, volume: 0.22 },
  spit: { wave: "square", from: 700, to: 180, duration: 0.14, volume: 0.2, duty: 0.3 },
  windup: { wave: "saw", from: 150, to: 520, duration: 0.35, volume: 0.16, vibrato: 2, vibratoRate: 20 },
  spawn: { wave: "sine", from: 140, to: 420, duration: 0.25, volume: 0.12 },
  mult: { wave: "square", from: "A5", arpeggio: [0, 7, 12], arpeggioRate: 0.04, duration: 0.14, volume: 0.2, duty: 0.25 },
  power: { wave: "square", from: "C5", arpeggio: [0, 4, 7, 12, 16], arpeggioRate: 0.05, duration: 0.35, volume: 0.28 },
  wave: { wave: "pulse", from: "E4", arpeggio: [0, 3, 7, 12, 15], arpeggioRate: 0.07, duration: 0.5, volume: 0.3 },
  clear: { wave: "square", from: "G5", arpeggio: [0, 4, 7, 12], arpeggioRate: 0.08, duration: 0.45, volume: 0.25, duty: 0.25 },
  nova: { wave: "noise", from: 300, to: 40, duration: 0.9, crush: 4, volume: 0.6 },
  die: { wave: "saw", from: 600, to: 40, duration: 1.1, crush: 5, volume: 0.45, vibrato: 3, vibratoRate: 14 },
  drop: { wave: "triangle", from: 500, to: 200, duration: 0.15, volume: 0.18 },
} as const;

const POINTS: Record<FoeType, number> = { slime: 10, gazer: 25, brute: 50, mite: 5, bat: 20 };
const HP: Record<FoeType, number> = { slime: 2, gazer: 3, brute: 8, mite: 1, bat: 2 };
const RADIUS: Record<FoeType, number> = { slime: 3.5, gazer: 3.5, brute: 5, mite: 2.5, bat: 3 };
/** Debris colors when each one bursts, and the stain it leaves. */
const GORE: Record<FoeType, Hex[]> = {
  slime: [C.l, C.l, C.n, C.e], gazer: [C.p, C.w, C.q, C.p], brute: [C.m, C.q, C.t, C.m], mite: [C.m, C.q], bat: [C.r, C.R, C.y],
};
const STAIN: Record<FoeType, Hex> = { slime: "#2c915650", gazer: "#ff70b038", brute: "#55299a70", mite: "#55299a60", bat: "#8f1d3c60" };
export const MAX_HP = 5;

export function newGame(mode: Mode) {
  "worklet";
  return {
    mode, attract: mode === "attract", t: 0, stop: 0, shake: 0, flash: 0, flashColor: "#ec3c55" as Hex,
    p: { x: 80, y: 104, vx: 0, vy: 0, hp: 3, inv: 0, face: 1, ax: 1, ay: 0, cd: 0, walk: 0, moving: false, spread: 0, rapid: 0, muzzle: 0, dead: false, shot: 0 },
    bullets: [] as { x: number; y: number; vx: number; vy: number; life: number }[],
    shots: [] as { x: number; y: number; vx: number; vy: number; life: number }[],
    foes: [] as Foe[],
    spawns: [] as { type: FoeType; x: number; y: number; t: number }[],
    parts: [] as Particle[],
    pops: [] as { x: number; y: number; text: string; c: Hex; life: number; big: boolean }[],
    items: [] as { type: string; x: number; y: number; life: number }[],
    stains: [] as { x: number; y: number; c: Hex; w: number; h: number }[],
    wave: 0, queue: [] as FoeType[], spawnCD: 0, waveDelay: 1.2, cleared: true,
    banner: "", sub: "", bannerT: 0,
    score: 0, mult: 1, chain: 0, multT: 0, kills: 0, best: 0,
    overT: 0, report: false, muted: false, sfxOn: true, hitSfx: false,
    ai: { tx: 80, ty: 104, retarget: 0 },
  };
}

function rnd(a: number, b: number) {
  "worklet";
  return a + Math.random() * (b - a);
}

function sfx(g: Game, spec: object) {
  "worklet";
  if (g.sfxOn) playSfx(spec as never);
}

function burst(g: Game, x: number, y: number, n: number, colors: Hex[], speed: number) {
  "worklet";
  for (let i = 0; i < n; i++) {
    if (g.parts.length > 240) g.parts.shift();
    const a = Math.random() * Math.PI * 2, v = speed * (0.3 + Math.random() * 0.9);
    const life = 0.25 + Math.random() * 0.45;
    g.parts.push({ x, y, vx: Math.cos(a) * v, vy: Math.sin(a) * v, life, max: life, c: colors[i % colors.length], s: Math.random() < 0.3 ? 2 : 1, drag: 5 });
  }
}

function pop(g: Game, x: number, y: number, text: string, c: Hex, big: boolean) {
  "worklet";
  if (g.pops.length > 6) g.pops.shift();
  g.pops.push({ x, y, text, c, life: big ? 1.1 : 0.75, big });
}

/** Keeps a round body (radius r) inside the walls and out of the pillars; true if it bumped. */
function pushOut(o: { x: number; y: number; vx: number; vy: number }, r: number) {
  "worklet";
  let hit = false;
  if (o.x < ARENA.left + r) { o.x = ARENA.left + r; o.vx = Math.abs(o.vx) * 0.3; hit = true; }
  if (o.x > ARENA.right - r) { o.x = ARENA.right - r; o.vx = -Math.abs(o.vx) * 0.3; hit = true; }
  if (o.y < ARENA.top + r) { o.y = ARENA.top + r; o.vy = Math.abs(o.vy) * 0.3; hit = true; }
  if (o.y > ARENA.bottom - r) { o.y = ARENA.bottom - r; o.vy = -Math.abs(o.vy) * 0.3; hit = true; }
  for (let i = 0; i < PILLARS.length; i++) {
    const [px, py, pw, ph] = PILLARS[i];
    const cx = Math.max(px, Math.min(o.x, px + pw)), cy = Math.max(py, Math.min(o.y, py + ph));
    const dx = o.x - cx, dy = o.y - cy, d2 = dx * dx + dy * dy;
    if (d2 < r * r) {
      hit = true;
      if (d2 > 0.0001) {
        const d = Math.sqrt(d2);
        o.x = cx + (dx / d) * r; o.y = cy + (dy / d) * r;
      } else {
        // The center is inside: out the nearest side.
        const l = o.x - px, rr = px + pw - o.x, t = o.y - py, b = py + ph - o.y, m = Math.min(l, rr, t, b);
        if (m === l) o.x = px - r; else if (m === rr) o.x = px + pw + r; else if (m === t) o.y = py - r; else o.y = py + ph + r;
      }
    }
  }
  return hit;
}

function solidAt(x: number, y: number) {
  "worklet";
  if (x < ARENA.left || x > ARENA.right || y < ARENA.top || y > ARENA.bottom) return true;
  for (let i = 0; i < PILLARS.length; i++) {
    const [px, py, pw, ph] = PILLARS[i];
    if (x >= px && x <= px + pw && y >= py && y <= py + ph) return true;
  }
  return false;
}

function waveQueue(n: number): FoeType[] {
  "worklet";
  const q: FoeType[] = [];
  const add = (type: FoeType, count: number) => { for (let i = 0; i < count; i++) q.push(type); };
  add("slime", 3 + Math.floor(n * 1.5));
  if (n >= 2) add("gazer", Math.floor((n + 1) / 2));
  if (n >= 3) add("brute", Math.floor((n - 1) / 2));
  if (n >= 4) add("bat", Math.min(n - 2, 6));
  if (n % 4 === 0) add("slime", n + 2); // a swarm wave
  for (let i = q.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    const t = q[i]; q[i] = q[j]; q[j] = t;
  }
  // Ease in: a wave opens with two slimes.
  for (let k = 0; k < 2; k++) {
    const i = q.indexOf("slime", k);
    if (i > k) { q.splice(i, 1); q.splice(k, 0, "slime"); }
  }
  return q;
}

function makeFoe(type: FoeType, x: number, y: number): Foe {
  "worklet";
  return {
    type, x, y, vx: 0, vy: 0, hp: HP[type], r: RADIUS[type], flash: 0, t: Math.random() * 0.5,
    cd: type === "gazer" ? 1.4 + Math.random() : type === "bat" ? 1 + Math.random() * 1.5 : 0,
    state: 0, dir: Math.random() < 0.5 ? -1 : 1, ang: Math.random() * Math.PI * 2, dx: 0, dy: 0, dead: false,
  };
}

function hurtPlayer(g: Game) {
  "worklet";
  const p = g.p;
  if (p.inv > 0 || p.dead) return;
  p.hp -= 1;
  p.inv = 1.5;
  g.shake = 6; g.stop = 9; g.flash = 0.3; g.flashColor = "#ec3c55";
  if (g.mult > 1) pop(g, p.x, p.y - 10, "COMBO LOST", C.r, false);
  g.mult = 1; g.chain = 0; g.multT = 0;
  // Shove everything nearby away and clear the orbs around you.
  for (let i = 0; i < g.foes.length; i++) {
    const e = g.foes[i];
    const dx = e.x - p.x, dy = e.y - p.y, d = Math.hypot(dx, dy) || 1;
    if (d < 36) { e.vx += (dx / d) * 160; e.vy += (dy / d) * 160; e.state = e.type === "bat" ? 0 : e.state; }
  }
  for (let i = 0; i < g.shots.length; i++) if (Math.hypot(g.shots[i].x - p.x, g.shots[i].y - p.y) < 26) g.shots[i].life = 0;
  burst(g, p.x, p.y, 16, [C.c, C.b, C.e, C.r], 90);
  if (g.sfxOn) { playSound("hurt"); haptic("heavy"); }
  if (p.hp <= 0) {
    p.dead = true;
    g.mode = "dead"; g.overT = 0; g.shake = 9; g.stop = 24; g.flash = 0.6; g.flashColor = "#ffffff";
    burst(g, p.x, p.y, 46, [C.c, C.b, C.e, C.y, C.o], 130);
    if (g.sfxOn) { sfx(g, SFX.die); playSound("boom"); haptic("error"); }
  }
}

function killFoe(g: Game, e: Foe, quiet: boolean) {
  "worklet";
  if (e.dead) return;
  e.dead = true;
  g.kills++;
  g.chain++;
  const mult = Math.min(8, 1 + Math.floor(g.chain / 5));
  if (mult > g.mult) {
    g.mult = mult;
    pop(g, 80, 30, "COMBO ×" + mult, C.y, true);
    sfx(g, SFX.mult);
  }
  g.multT = 3.2;
  const pts = POINTS[e.type] * g.mult;
  g.score += pts;
  pop(g, e.x, e.y - 6, "+" + pts, g.mult > 1 ? C.y : C.w, false);
  burst(g, e.x, e.y, e.type === "brute" ? 26 : 13, GORE[e.type], e.type === "brute" ? 110 : 80);
  // A stain on the floor (a few stay).
  while (g.stains.length > 60) g.stains.shift();
  const big = e.type === "brute" ? 2 : 1;
  g.stains.push({ x: Math.round(e.x - 2 * big), y: Math.round(e.y), c: STAIN[e.type], w: 5 * big, h: 2 * big });
  g.stains.push({ x: Math.round(e.x + rnd(-6, 5)), y: Math.round(e.y + rnd(-4, 4)), c: STAIN[e.type], w: 1, h: 1 });
  g.stains.push({ x: Math.round(e.x + rnd(-6, 5)), y: Math.round(e.y + rnd(-4, 4)), c: STAIN[e.type], w: 2, h: 1 });
  if (!quiet) {
    g.shake = Math.min(7, g.shake + (e.type === "brute" ? 4 : 1.6));
    g.stop = Math.max(g.stop, e.type === "brute" ? 6 : 2);
    sfx(g, e.type === "slime" || e.type === "mite" ? SFX.squish : SFX.kill);
    if (e.type === "brute" && g.sfxOn) playSound("boom", { volume: 0.6 });
    if (g.sfxOn) haptic(e.type === "brute" ? "medium" : "light");
  }
  if (e.type === "brute") {
    for (let i = 0; i < 3; i++) {
      const a = (i / 3) * Math.PI * 2 + Math.random();
      const m = makeFoe("mite", e.x + Math.cos(a) * 4, e.y + Math.sin(a) * 4);
      m.vx = Math.cos(a) * 90; m.vy = Math.sin(a) * 90; m.flash = 0.15;
      g.foes.push(m);
    }
  }
  // Drops.
  const r = Math.random();
  const luck = e.type === "brute" ? 3 : 1;
  if (r < 0.03 * luck && g.p.hp < MAX_HP) g.items.push({ type: "heart", x: e.x, y: e.y, life: 9 });
  else if (r < 0.08 * luck) {
    const k = Math.random();
    g.items.push({ type: k < 0.42 ? "trident" : k < 0.84 ? "bolt" : "nova", x: e.x, y: e.y, life: 9 });
  }
}

function spawnPoint(g: Game) {
  "worklet";
  for (let tries = 0; tries < 30; tries++) {
    const x = rnd(ARENA.left + 10, ARENA.right - 10), y = rnd(ARENA.top + 12, ARENA.bottom - 10);
    if (Math.hypot(x - g.p.x, y - g.p.y) < 58) continue;
    let ok = true;
    for (let i = 0; i < PILLARS.length; i++) {
      const [px, py, pw, ph] = PILLARS[i];
      if (x > px - 8 && x < px + pw + 8 && y > py - 8 && y < py + ph + 8) ok = false;
    }
    if (ok) return { x, y };
  }
  return { x: g.p.x < 80 ? 140 : 20, y: g.p.y < 100 ? 170 : 30 };
}

/** The attract mode's player: keeps away from danger, drifts about, grabs pickups, shoots the nearest. */
function autopilot(g: Game): Input {
  "worklet";
  const p = g.p;
  let mx = 0, my = 0;
  g.ai.retarget -= 1 / 60;
  if (g.ai.retarget <= 0) {
    g.ai.retarget = rnd(1.2, 2.6);
    g.ai.tx = rnd(30, 130); g.ai.ty = rnd(40, 160);
  }
  const tx = g.ai.tx - p.x, ty = g.ai.ty - p.y, td = Math.hypot(tx, ty) || 1;
  mx += (tx / td) * 0.5; my += (ty / td) * 0.5;
  for (let i = 0; i < g.items.length; i++) {
    const it = g.items[i];
    const dx = it.x - p.x, dy = it.y - p.y, d = Math.hypot(dx, dy) || 1;
    if (d < 70) { mx += (dx / d) * 1.2; my += (dy / d) * 1.2; }
  }
  for (let i = 0; i < g.foes.length; i++) {
    const e = g.foes[i];
    const dx = p.x - e.x, dy = p.y - e.y, d = Math.hypot(dx, dy) || 1;
    if (d < 48) { const w = (48 - d) / 48 * 3.2; mx += (dx / d) * w; my += (dy / d) * w; }
  }
  for (let i = 0; i < g.shots.length; i++) {
    const s = g.shots[i];
    const dx = p.x - s.x, dy = p.y - s.y, d = Math.hypot(dx, dy) || 1;
    if (d < 26) { const w = (26 - d) / 26 * 3; mx += (-s.vy / 60) * w * Math.sign(dx * -s.vy + dy * s.vx || 1); my += (s.vx / 60) * w * Math.sign(dx * -s.vy + dy * s.vx || 1); }
  }
  // Away from the walls.
  if (p.x < 22) mx += 0.8; if (p.x > 138) mx -= 0.8; if (p.y < 30) my += 0.8; if (p.y > 170) my -= 0.8;
  const m = Math.hypot(mx, my);
  if (m > 1) { mx /= m; my /= m; }
  let ax = 0, ay = 0, aiming = false, best = 1e9;
  for (let i = 0; i < g.foes.length; i++) {
    const e = g.foes[i];
    const d = Math.hypot(e.x - p.x, e.y - p.y);
    if (d < best) { best = d; ax = e.x - p.x; ay = e.y - p.y; }
  }
  if (best < 130) { const d = Math.hypot(ax, ay) || 1; ax /= d; ay /= d; aiming = true; }
  return { x: m > 0.15 ? mx : 0, y: m > 0.15 ? my : 0, aimX: ax, aimY: ay, aiming, a: false };
}

/** One 1/60 s step of the game. */
export function stepGame(g: Game, inp: Input, dt: number) {
  "worklet";
  if (g.stop > 0) { g.stop -= 1; return; }
  g.t += dt;
  g.hitSfx = false;
  g.sfxOn = g.mode === "play" && !g.muted;
  const p = g.p;
  const live = g.mode === "play" || g.mode === "attract";
  if (g.mode === "attract") inp = autopilot(g);
  const sp = Math.min(1.9, 1 + (g.wave - 1) * 0.08);

  // MARK: the keeper
  if (live && !p.dead) {
    let mx = inp.x, my = inp.y;
    const ml = Math.hypot(mx, my);
    if (ml > 1) { mx /= ml; my /= ml; }
    const k = Math.min(1, 16 * dt);
    p.vx += (mx * 64 - p.vx) * k;
    p.vy += (my * 64 - p.vy) * k;
    p.x += p.vx * dt; p.y += p.vy * dt;
    pushOut(p, 3);
    p.moving = ml > 0.1;
    if (p.moving) p.walk += dt * 8;
    p.inv = Math.max(0, p.inv - dt);
    p.spread = Math.max(0, p.spread - dt);
    p.rapid = Math.max(0, p.rapid - dt);
    p.muzzle = Math.max(0, p.muzzle - dt);
    p.cd -= dt;

    // Aim: the right stick, else the nearest foe in reach (slower, unless A is held).
    let ax = 0, ay = 0, fire = false, rate = 0.11;
    if (inp.aiming && (inp.aimX !== 0 || inp.aimY !== 0)) {
      const l = Math.hypot(inp.aimX, inp.aimY);
      ax = inp.aimX / l; ay = inp.aimY / l; fire = true;
    } else {
      let best = 115;
      for (let i = 0; i < g.foes.length; i++) {
        const e = g.foes[i];
        const d = Math.hypot(e.x - p.x, e.y - p.y);
        if (d < best) { best = d; ax = (e.x - p.x) / d; ay = (e.y - p.y) / d; fire = true; }
      }
      rate = inp.a ? 0.11 : 0.19;
    }
    if (p.rapid > 0) rate *= 0.55;
    if (fire) {
      p.ax = ax; p.ay = ay;
      if (Math.abs(ax) > 0.2) p.face = ax > 0 ? 1 : -1;
      if (p.cd <= 0) {
        p.cd = rate;
        const spread = p.spread > 0 ? [-0.22, 0, 0.22] : [0];
        for (let i = 0; i < spread.length; i++) {
          const a = Math.atan2(ay, ax) + spread[i] + rnd(-0.04, 0.04);
          g.bullets.push({ x: p.x + Math.cos(a) * 5, y: p.y - 1 + Math.sin(a) * 5, vx: Math.cos(a) * 190, vy: Math.sin(a) * 190, life: 0.9 });
        }
        p.muzzle = 0.05;
        p.vx -= ax * 10; p.vy -= ay * 10;
        p.shot++;
        sfx(g, p.shot % 2 ? SFX.shot1 : SFX.shot2);
      }
    } else if (Math.abs(p.vx) > 5) {
      p.face = p.vx > 0 ? 1 : -1;
    }
  }

  // MARK: waves
  if (g.mode === "play" || g.mode === "attract") {
    const empty = g.queue.length === 0 && g.foes.length === 0 && g.spawns.length === 0;
    if (empty && !g.cleared) {
      g.cleared = true;
      g.waveDelay = 2.4;
      const bonus = 100 * g.wave;
      g.score += bonus;
      g.banner = "WAVE " + g.wave + " CLEAR"; g.sub = "+" + bonus; g.bannerT = 2.0;
      sfx(g, SFX.clear);
      if (g.sfxOn) haptic("success");
    } else if (empty && g.cleared) {
      g.waveDelay -= dt;
      // The demo starts over after a while, so the title always shows a fresh fight.
      if (g.waveDelay <= 0 && g.attract && g.wave >= 7) Object.assign(g, newGame("attract"));
      else if (g.waveDelay <= 0) {
        g.wave++;
        g.cleared = false;
        g.queue = waveQueue(g.wave);
        g.spawnCD = 0.4;
        g.banner = "WAVE " + g.wave;
        g.sub = g.wave === 1 ? "SURVIVE" : g.wave % 4 === 0 ? "SWARM!" : g.wave === 2 ? "GAZERS SPIT" : g.wave === 3 ? "BRUTES SPLIT" : g.wave === 4 ? "BATS DASH" : "";
        g.bannerT = 2.0;
        sfx(g, SFX.wave);
      }
    }
    g.spawnCD -= dt;
    const cap = Math.min(16, 4 + Math.floor(g.wave * 1.5));
    if (g.queue.length > 0 && g.spawnCD <= 0 && g.foes.length + g.spawns.length < cap) {
      const type = g.queue.shift() as FoeType;
      const at = spawnPoint(g);
      g.spawns.push({ type, x: at.x, y: at.y, t: 0.8 });
      g.spawnCD = Math.max(0.3, 0.95 - g.wave * 0.06);
      sfx(g, SFX.spawn);
    }
  }
  for (let i = g.spawns.length - 1; i >= 0; i--) {
    const s = g.spawns[i];
    s.t -= dt;
    if (s.t <= 0) {
      g.spawns.splice(i, 1);
      const f = makeFoe(s.type, s.x, s.y);
      f.flash = 0.12;
      g.foes.push(f);
      burst(g, s.x, s.y, 8, [C.m, C.q, C.t], 50);
    }
  }
  g.bannerT = Math.max(0, g.bannerT - dt);

  // MARK: foes
  for (let i = 0; i < g.foes.length; i++) {
    const e = g.foes[i];
    e.flash = Math.max(0, e.flash - dt);
    e.t += dt;
    const dx = p.x - e.x, dy = p.y - e.y, d = Math.hypot(dx, dy) || 1;
    const ux = dx / d, uy = dy / d;
    const chase = live && !p.dead;
    let drag = 6;
    if (e.type === "slime") {
      if (e.t >= 0.75) {
        e.t -= 0.75;
        if (chase) { e.vx = ux * 62 * sp + rnd(-12, 12); e.vy = uy * 62 * sp + rnd(-12, 12); }
      }
      drag = 4.5;
    } else if (e.type === "mite") {
      const tx = chase ? ux * 44 * sp : Math.cos(e.ang) * 10, ty = chase ? uy * 44 * sp : Math.sin(e.ang) * 10;
      e.vx += (tx - e.vx) * Math.min(1, 4 * dt); e.vy += (ty - e.vy) * Math.min(1, 4 * dt);
      drag = 0;
    } else if (e.type === "brute") {
      const tx = chase ? ux * 15 * sp : 0, ty = chase ? uy * 15 * sp : 0;
      e.vx += (tx - e.vx) * Math.min(1, 3 * dt); e.vy += (ty - e.vy) * Math.min(1, 3 * dt);
      drag = 0;
    } else if (e.type === "gazer") {
      if (Math.random() < dt * 0.4) e.dir = -e.dir;
      const radial = d > 66 ? 1 : d < 46 ? -1 : 0;
      const tx = chase ? ux * radial * 26 - uy * e.dir * 16 : 0, ty = chase ? uy * radial * 26 + ux * e.dir * 16 : 0;
      e.vx += (tx - e.vx) * Math.min(1, 3 * dt); e.vy += (ty - e.vy) * Math.min(1, 3 * dt);
      drag = 0;
      if (chase) {
        e.cd -= dt;
        if (e.state === 0 && e.cd <= 0.5) { e.state = 1; sfx(g, SFX.charge); }
        if (e.cd <= 0) {
          e.state = 0;
          e.cd = Math.max(1.1, 2.6 - g.wave * 0.15) + Math.random() * 0.8;
          const n = g.wave >= 6 ? 3 : 1;
          for (let k = 0; k < n; k++) {
            const a = Math.atan2(uy, ux) + (k - (n - 1) / 2) * 0.32;
            g.shots.push({ x: e.x + Math.cos(a) * 4, y: e.y + Math.sin(a) * 4, vx: Math.cos(a) * 66, vy: Math.sin(a) * 66, life: 4 });
          }
          e.vx -= ux * 30; e.vy -= uy * 30;
          sfx(g, SFX.spit);
        }
      }
    } else if (e.type === "bat") {
      if (e.state === 0) {
        e.ang += dt * 1.9 * e.dir;
        const tx = p.x + Math.cos(e.ang) * 40 - e.x, ty = p.y + Math.sin(e.ang) * 40 - e.y;
        e.vx += (Math.max(-55, Math.min(55, tx * 3)) - e.vx) * Math.min(1, 5 * dt);
        e.vy += (Math.max(-55, Math.min(55, ty * 3)) - e.vy) * Math.min(1, 5 * dt);
        drag = 0;
        if (chase) e.cd -= dt;
        if (e.cd <= 0) { e.state = 1; e.cd = 0.42; e.dx = ux; e.dy = uy; sfx(g, SFX.windup); }
      } else if (e.state === 1) {
        e.cd -= dt; drag = 12;
        e.dx = ux; e.dy = uy;
        if (e.cd <= 0) { e.state = 2; e.cd = 0.38; }
      } else {
        e.cd -= dt; drag = 0;
        e.vx = e.dx * 165 * sp; e.vy = e.dy * 165 * sp;
        if (e.cd <= 0) { e.state = 0; e.cd = rnd(1.4, 2.6); e.ang = Math.atan2(e.y - p.y, e.x - p.x); }
      }
    }
    if (drag > 0) { const f = Math.max(0, 1 - drag * dt); e.vx *= f; e.vy *= f; }
    e.x += e.vx * dt; e.y += e.vy * dt;
    if (pushOut(e, e.r) && e.type === "bat" && e.state === 2) { e.state = 0; e.cd = rnd(1.2, 2); }
    // Touching the keeper hurts.
    if (chase && p.inv <= 0 && d < e.r + 2.5 && g.mode !== "dead") hurtPlayer(g);
  }
  // Keep them from stacking up.
  for (let i = 0; i < g.foes.length; i++) {
    const a = g.foes[i];
    for (let j = i + 1; j < g.foes.length; j++) {
      const b = g.foes[j];
      const dx = b.x - a.x, dy = b.y - a.y, min = a.r + b.r + 1, d2 = dx * dx + dy * dy;
      if (d2 < min * min && d2 > 0.0001) {
        const d = Math.sqrt(d2), push = (min - d) / 2;
        a.x -= (dx / d) * push; a.y -= (dy / d) * push;
        b.x += (dx / d) * push; b.y += (dy / d) * push;
      }
    }
  }

  // MARK: bullets
  for (let i = g.bullets.length - 1; i >= 0; i--) {
    const b = g.bullets[i];
    b.x += b.vx * dt; b.y += b.vy * dt; b.life -= dt;
    let gone = b.life <= 0;
    if (!gone && solidAt(b.x, b.y)) {
      gone = true;
      burst(g, b.x - b.vx * dt, b.y - b.vy * dt, 3, [C.y, C.o], 40);
    }
    if (!gone) {
      for (let j = 0; j < g.foes.length; j++) {
        const e = g.foes[j];
        if (e.dead) continue;
        const dx = e.x - b.x, dy = e.y - b.y;
        if (dx * dx + dy * dy < (e.r + 2) * (e.r + 2)) {
          gone = true;
          e.hp -= 1;
          e.flash = 0.07;
          const push = e.type === "brute" ? 0.08 : 0.25;
          e.vx += b.vx * push; e.vy += b.vy * push;
          burst(g, b.x, b.y, 3, [C.y, C.w], 50);
          if (!g.hitSfx) { g.hitSfx = true; sfx(g, SFX.hit); }
          if (e.hp <= 0) killFoe(g, e, false);
          break;
        }
      }
    }
    if (gone) g.bullets.splice(i, 1);
  }
  for (let i = g.shots.length - 1; i >= 0; i--) {
    const s = g.shots[i];
    s.x += s.vx * dt; s.y += s.vy * dt; s.life -= dt;
    let gone = s.life <= 0 || solidAt(s.x, s.y);
    if (!gone && live && !p.dead && p.inv <= 0 && Math.hypot(s.x - p.x, s.y - p.y) < 4.5) { gone = true; hurtPlayer(g); }
    if (gone) { burst(g, s.x, s.y, 4, [C.p, C.w], 35); g.shots.splice(i, 1); }
  }
  if (g.foes.some((e) => e.dead)) g.foes = g.foes.filter((e) => !e.dead);

  // MARK: pickups
  for (let i = g.items.length - 1; i >= 0; i--) {
    const it = g.items[i];
    it.life -= dt;
    if (it.life <= 0) { g.items.splice(i, 1); continue; }
    if (live && !p.dead && Math.hypot(it.x - p.x, it.y - p.y) < 8) {
      g.items.splice(i, 1);
      burst(g, it.x, it.y, 12, [C.w, C.y, C.c], 70);
      if (it.type === "heart") {
        p.hp = Math.min(MAX_HP, p.hp + 1);
        pop(g, it.x, it.y - 8, "+1 ♥", C.r, false);
        if (g.sfxOn) playSound("pickup");
      } else if (it.type === "trident") {
        p.spread = 12; pop(g, 80, 30, "TRIPLE SHOT", C.c, true); sfx(g, SFX.power);
      } else if (it.type === "bolt") {
        p.rapid = 12; pop(g, 80, 30, "RAPID FIRE", C.y, true); sfx(g, SFX.power);
      } else {
        pop(g, 80, 30, "NOVA!", C.w, true);
        g.flash = 0.45; g.flashColor = "#ffd84a"; g.shake = 8; g.stop = 10;
        for (let j = 0; j < g.foes.length; j++) killFoe(g, g.foes[j], true);
        g.foes = g.foes.filter((e) => !e.dead);
        g.shots = [];
        burst(g, p.x, p.y, 40, [C.y, C.o, C.w], 160);
        sfx(g, SFX.nova);
        if (g.sfxOn) haptic("heavy");
      }
      if (g.sfxOn) haptic("medium");
    }
  }

  // MARK: combo timer
  if (g.multT > 0) {
    g.multT -= dt;
    if (g.multT <= 0 && g.mult > 1) { g.mult = 1; g.chain = 0; sfx(g, SFX.drop); }
    if (g.multT <= 0) g.chain = 0;
  }

  // MARK: particles and pop-ups
  for (let i = g.parts.length - 1; i >= 0; i--) {
    const q = g.parts[i];
    q.life -= dt;
    if (q.life <= 0) { g.parts.splice(i, 1); continue; }
    const f = Math.max(0, 1 - q.drag * dt);
    q.vx *= f; q.vy *= f;
    q.x += q.vx * dt; q.y += q.vy * dt;
  }
  // Embers rising from the braziers.
  if (Math.random() < dt * 7) {
    const [px, py] = PILLARS[Math.floor(Math.random() * 4)];
    const life = rnd(0.6, 1.3);
    g.parts.push({ x: px + rnd(5, 11), y: py + 2, vx: rnd(-6, 6), vy: rnd(-26, -14), life, max: life, c: Math.random() < 0.5 ? C.o : C.y, s: 1, drag: 0.5 });
  }
  for (let i = g.pops.length - 1; i >= 0; i--) {
    const q = g.pops[i];
    q.life -= dt;
    if (!q.big) q.y -= dt * 14;
    if (q.life <= 0) g.pops.splice(i, 1);
  }

  g.shake = Math.max(0, g.shake - dt * 22);
  g.flash = Math.max(0, g.flash - dt);

  // MARK: death
  if (g.mode === "dead") {
    g.overT += dt;
    if (g.overT > 1.8) {
      if (g.attract) Object.assign(g, newGame("attract"));
      else { g.mode = "over"; g.report = true; }
    }
  }
}
