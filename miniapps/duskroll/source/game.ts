// Duskroll's simulation: one state object the frame loop mutates in place on
// the main thread. The world scrolls toward the camera (+z) and the marble
// stays near z = 0, so pools of obstacles and gems are recycled by distance.
import { playSound, playSfx, haptic, runOnJS } from "swiftjsx";

export const LANE_W = 1.4;      // meters between lane centers
export const R = 0.36;          // the marble's radius
export const P = 12;            // the track's repeating segment length
export const SEGS = 8;          // segments drawn (the track reaches ~96 m ahead)
export const AHEAD = 80;        // rows spawn this far ahead
export const NH = 9;            // hurdles (jump them)
export const NP = 8;            // pillars (steer around them)
export const NG = 18;           // gems
export const HURDLE_H = 0.55, HURDLE_D = 0.5, PILLAR_H = 2.3, PILLAR_W = 1.0, PILLAR_D = 0.9;
const GRAVITY = 36, JUMP_V = 10.5, SLAM_V = -22;
/** How far below a hurdle's top the marble can be and still land on it. */
const STEP = 0.28;

export type Thing = { d: number; lane: number; on: boolean; y: number; born: number };
export type Row = { d: number; k: number[]; gem: number };
export type Game = {
  mode: number;          // 0 attract, 1 playing, 2 crashing, 3 over
  auto: boolean;
  t: number; dist: number; speed: number;
  lane: number; x: number; y: number; vy: number; z: number; vz: number; vx: number; air: boolean;
  roll: number; spin: number; lean: number; sq: number; sqv: number;
  buffer: number; stop: number; dead: number; flash: number;
  shield: boolean; shieldT: number;
  nextRow: number; rowN: number; lastShield: number;
  hz: Thing[]; pz: Thing[]; gm: Thing[]; sh: Thing; rows: Row[]; ri: number;
  gems: number; chain: number; lastGem: number; hud: number; mile: number;
  pl: boolean; pr: boolean; pj: boolean; ps: boolean;
  sx: number; sy: number; swUsedY: boolean; moved: boolean;
  gemFx: number; hitFx: number; quiet: boolean; dragging: boolean;
  /** A finger, A or up held down: the marble keeps hopping. */
  hold: boolean; touchT: number;
  /** A demo run: the autopilot plays with the HUD up (long-press the title). */
  pilot: boolean;
};

export function fresh(auto: boolean, pilot = false): Game {
  "worklet";
  const thing = () => ({ d: -999, lane: 0, on: false, y: 0, born: 0 });
  const hz = [], pz = [], gm = [], rows = [];
  for (let i = 0; i < NH; i++) hz.push(thing());
  for (let i = 0; i < NP; i++) pz.push(thing());
  for (let i = 0; i < NG; i++) gm.push(thing());
  for (let i = 0; i < 10; i++) rows.push({ d: -999, k: [0, 0, 0], gem: -1 });
  return {
    mode: auto ? 0 : 1, auto, t: 0, dist: 0, speed: 10,
    lane: 0, x: 0, y: 0, vy: 0, z: 0, vz: 0, vx: 0, air: false,
    roll: 0, spin: 0, lean: 0, sq: 0, sqv: 0,
    buffer: 0, stop: 0, dead: 0, flash: 0,
    shield: false, shieldT: 0,
    nextRow: auto ? 26 : 34, rowN: 0, lastShield: 0,
    hz, pz, gm, sh: thing(), rows, ri: 0,
    gems: 0, chain: 0, lastGem: -9, hud: -1, mile: 0,
    pl: false, pr: false, pj: false, ps: false,
    sx: 0, sy: 0, swUsedY: false, moved: false,
    gemFx: 0, hitFx: 0, quiet: auto, dragging: false, hold: false, touchT: 0, pilot,
  };
}

export function score(g: Game): number {
  "worklet";
  return Math.floor(g.dist) + g.gems * 10;
}

// MARK: Actions (from the pad, swipes, or the autopilot)

export function steer(g: Game, dir: number) {
  "worklet";
  const lane = Math.max(-1, Math.min(1, g.lane + dir));
  if (lane === g.lane || g.mode > 1) return;
  g.lane = lane;
  if (!g.quiet) playSfx({ wave: "triangle", from: 420, to: 720, duration: 0.07, volume: 0.22 });
  if (!g.auto) haptic("selection");
}

export function jump(g: Game) {
  "worklet";
  if (g.mode > 1) return;
  if (g.air) { g.buffer = 0.14; return; }
  g.air = true;
  g.vy = JUMP_V;
  g.sq = -0.32; g.sqv = 0;
  if (!g.quiet) playSfx({ wave: "square", from: 300, to: 820, duration: 0.15, volume: 0.28, duty: 0.3 });
  if (!g.auto) haptic("light");
}

export function slam(g: Game) {
  "worklet";
  if (g.mode > 1 || !g.air || g.vy < SLAM_V * 0.5) return;
  g.vy = SLAM_V;
  if (!g.quiet) playSfx({ wave: "saw", from: 700, to: 110, duration: 0.14, volume: 0.22 });
}

// MARK: Spawning

function slot(pool: Thing[]): Thing | null {
  "worklet";
  for (let i = 0; i < pool.length; i++) if (!pool[i].on) return pool[i];
  return null;
}

function put(pool: Thing[], d: number, lane: number, y: number, t: number) {
  "worklet";
  const s = slot(pool);
  if (!s) return;
  s.d = d; s.lane = lane; s.y = y; s.on = true; s.born = t;
}

/** A line of gems along a lane, or an arc that a jump over a hurdle sweeps through. */
function gemLine(g: Game, d: number, lane: number, arc: boolean) {
  "worklet";
  const n = arc ? 5 : 4;
  for (let i = 0; i < n; i++) {
    let off: number, y: number;
    if (arc) {
      // Where the marble is when it jumps from the AI's take-off point.
      off = (i - 2) * 1.15;
      const lead = Math.max(2.2, g.speed * 0.2);
      const tt = (off + lead) / g.speed;
      y = Math.max(0.15, JUMP_V * tt - (GRAVITY / 2) * tt * tt);
    } else {
      off = (i - 1.5) * 1.6;
      y = 0.12;
    }
    put(g.gm, d + off, lane, y, g.t);
  }
}

function spawnRow(g: Game, d: number) {
  "worklet";
  const level = Math.min(1, g.dist / 1400);
  const r = Math.random();
  const a = Math.floor(Math.random() * 3) - 1;
  const others = [-1, 0, 1].filter((l) => l !== a);
  const b = others[Math.floor(Math.random() * 2)];
  const c = others[0] === b ? others[1] : others[0];
  const k = [0, 0, 0];
  let gemLane = -9, arc = false;
  g.rowN++;
  if (g.rowN <= 3 && !g.auto) {
    // The same gentle start every run: hop a hurdle, steer around a pillar, hop a wall.
    if (g.rowN === 1) { k[1] = 1; gemLane = 0; arc = true; }
    else if (g.rowN === 2) { k[1] = 2; gemLane = -1; }
    else { k[0] = 1; k[1] = 1; k[2] = 1; gemLane = -1; arc = true; }
  } else if (r < 0.26 - level * 0.12) {
    k[a + 1] = 1; gemLane = a; arc = true;                          // hurdle, gems over it
  } else if (r < 0.46 - level * 0.14) {
    k[a + 1] = 2; gemLane = b;                                       // a pillar
  } else if (r < 0.64 - level * 0.08) {
    k[a + 1] = 2; k[b + 1] = 2; gemLane = c;                         // a gate: one free lane
  } else if (r < 0.8) {
    k[0] = 1; k[1] = 1; k[2] = 1; gemLane = a; arc = true;          // a wall of hurdles
  } else {
    k[a + 1] = 2; k[b + 1] = 1; gemLane = c;                         // pillar + hurdle
    if (Math.random() < 0.5) { gemLane = b; arc = true; }
  }
  for (let l = -1; l <= 1; l++) {
    if (k[l + 1] === 1) put(g.hz, d, l, 0, g.t);
    if (k[l + 1] === 2) put(g.pz, d, l, 0, g.t);
  }
  // Now and then a bubble shield instead of gems, in a free lane.
  if (!g.shield && !g.sh.on && g.dist - g.lastShield > 450 && g.dist > 250 && gemLane > -9 && k[gemLane + 1] === 0) {
    g.lastShield = g.dist;
    g.sh.d = d; g.sh.lane = gemLane; g.sh.on = true; g.sh.y = 0.25; g.sh.born = g.t;
  } else if (gemLane > -9) {
    gemLine(g, d, gemLane, arc);
  }
  const row = g.rows[g.ri];
  row.d = d; row.k[0] = k[0]; row.k[1] = k[1]; row.k[2] = k[2]; row.gem = gemLane;
  g.ri = (g.ri + 1) % g.rows.length;
}

// MARK: The autopilot (attract mode)

function autopilot(g: Game) {
  "worklet";
  let next: Row | null = null;
  for (let i = 0; i < g.rows.length; i++) {
    const r = g.rows[i];
    if (r.d - g.dist > -0.2 && (!next || r.d < next.d)) next = r;
  }
  if (!next) return;
  const ahead = next.d - g.dist;
  if (ahead < g.speed * 1.1) {
    let best = g.lane, bestCost = 1e9;
    for (let l = -1; l <= 1; l++) {
      const kind = next.k[l + 1];
      let cost = kind === 2 ? 100 : kind === 1 ? 1.5 : 0;
      cost += Math.abs(l - g.lane) * 0.6;
      if (next.gem === l) cost -= 1.2;
      if (cost < bestCost) { bestCost = cost; best = l; }
    }
    // One lane at a time, once the last move has mostly finished.
    if (best !== g.lane && Math.abs(g.x - g.lane * LANE_W) < 0.35) steer(g, best > g.lane ? 1 : -1);
  }
  if (next.k[g.lane + 1] === 1 && !g.air && ahead < Math.max(2.2, g.speed * 0.2) + 0.3 && ahead > 0.3) jump(g);
}

// MARK: The frame

export type Hooks = {
  onHud: (score: number, gems: number) => void;
  onGem: () => void;
  onSmash: () => void;
  onShield: () => void;
  onCrash: () => void;
  onOver: (score: number, gems: number, dist: number) => void;
  onMile: (m: number) => void;
};

export function step(g: Game, dt: number, hooks: Hooks) {
  "worklet";
  g.t += dt;
  g.flash = Math.max(0, g.flash - dt * 3);
  if (g.stop > 0) { g.stop -= dt; return; }   // hit-stop
  if ((g.auto && g.mode === 0) || (g.pilot && g.mode === 1)) autopilot(g);

  // Distance and speed.
  if (g.mode <= 1) {
    g.speed = 10 + 13.5 * (1 - Math.exp(-g.dist / 1300));
  } else {
    g.speed *= Math.exp(-dt * 16);   // the world stops dead; the marble bounces back
  }
  g.dist += g.speed * dt;

  // Spawn rows ahead.
  if (g.mode <= 1) {
    while (g.nextRow < g.dist + AHEAD) {
      spawnRow(g, g.nextRow);
      const gap = Math.max(13, 25 - g.dist * 0.0075);
      g.nextRow += g.rowN < 3 && !g.auto ? 24 : gap + Math.random() * 4;
    }
  }

  // The marble.
  if (g.mode <= 1) {
    const tx = g.lane * LANE_W;
    const before = g.x;
    g.x += (tx - g.x) * (1 - Math.exp(-dt * 15));
    const vx = (g.x - before) / Math.max(dt, 1e-4);
    g.lean += (-vx * 3.2 - g.lean) * (1 - Math.exp(-dt * 12));
    // Hurdles are solid on top: land on one (or roll over it) instead of crashing.
    const floor = hurdleTop(g);
    if (!g.air && g.y > floor + 0.001) { g.air = true; g.vy = 0; }
    if (g.air) {
      g.vy -= GRAVITY * dt;
      g.y += g.vy * dt;
      if (g.y <= floor && g.vy > 0) {
        g.y = floor;   // rising through a hurdle's edge: hop up onto it
      } else if (g.y <= floor) {
        const impact = -g.vy;
        g.y = floor; g.vy = 0; g.air = false;
        g.sq = Math.min(0.42, impact * 0.02); g.sqv = 0;
        if (!g.quiet) playSound("land", { volume: Math.min(0.5, impact * 0.025), pitch: (floor > 0 ? 1.3 : 0.9) + Math.random() * 0.2 });
        if (!g.auto && impact > 16) haptic("medium");
        if (g.buffer > 0) { g.buffer = 0; jump(g); }
      }
    }
    if (g.hold && !g.air && g.mode === 1) jump(g);
    g.buffer = Math.max(0, g.buffer - dt);
    g.roll += (g.speed * dt / R) * 57.2958;
  } else {
    // Knocked off the track: tumble, bounce, settle.
    g.vy -= 30 * dt;
    g.y += g.vy * dt; g.z += g.vz * dt; g.x += g.vx * dt;
    g.vz *= Math.exp(-dt * 1.2); g.vx *= Math.exp(-dt * 1.2);
    if (Math.abs(g.x) > 1.95) { g.x = Math.sign(g.x) * 1.95; g.vx = -g.vx * 0.5; }
    if (g.y <= 0) {
      g.y = 0;
      if (g.vy < -3) { g.sq = Math.min(0.4, -g.vy * 0.03); g.sqv = 0; }
      g.vy = -g.vy * 0.42;
      if (g.vy < 1) g.vy = 0;
    }
    g.roll += g.spin * dt;
    g.spin *= Math.exp(-dt * 1.5);
    g.lean *= Math.exp(-dt * 3);
    g.dead += dt;
    if (g.mode === 2 && g.dead > 1.25) {
      if (g.auto) {
        // The attract run starts over by itself.
        const n = fresh(true);
        for (const key in n) (g as any)[key] = (n as any)[key];
        return;
      }
      g.mode = 3;
      runOnJS(hooks.onOver)(score(g), g.gems, Math.floor(g.dist));
    }
  }
  // Squash and stretch: a stiff spring back to round.
  g.sqv += (-320 * g.sq - 15 * g.sqv) * dt;
  g.sq += g.sqv * dt;
  if (g.shield) g.shieldT += dt;

  // Recycle what's behind, and check what's close.
  if (g.mode <= 1) collide(g, hooks);
  else {
    for (let i = 0; i < g.gm.length; i++) if (g.gm[i].on && g.gm[i].d < g.dist - 6) g.gm[i].on = false;
  }
  for (let i = 0; i < g.hz.length; i++) if (g.hz[i].on && g.hz[i].d < g.dist - 8) g.hz[i].on = false;
  for (let i = 0; i < g.pz.length; i++) if (g.pz[i].on && g.pz[i].d < g.dist - 8) g.pz[i].on = false;
  if (g.sh.on && g.sh.d < g.dist - 6) g.sh.on = false;

  // The HUD hears about the score every few meters; milestones every 250 m.
  if (g.mode === 1) {
    const h = Math.floor(g.dist / 4);
    if (h !== g.hud) { g.hud = h; runOnJS(hooks.onHud)(score(g), g.gems); }
    const m = Math.floor(g.dist / 250);
    if (m > g.mile) {
      g.mile = m;
      if (!g.quiet) playSfx({ wave: "pulse", from: "C6", arpeggio: [0, 4, 7, 12], arpeggioRate: 0.06, duration: 0.32, volume: 0.25 });
      runOnJS(hooks.onMile)(m * 250);
    }
  }
}

/** The height under the marble: a hurdle's top if it's over one and high enough to step onto it. */
function hurdleTop(g: Game): number {
  "worklet";
  for (let i = 0; i < g.hz.length; i++) {
    const o = g.hz[i];
    if (!o.on) continue;
    const ahead = o.d - g.dist;
    if (Math.abs(ahead) < HURDLE_D / 2 + R * 0.8 && Math.abs(o.lane * LANE_W - g.x) < 0.55 + R * 0.6 && g.y >= HURDLE_H - STEP) return HURDLE_H;
  }
  return 0;
}

function collide(g: Game, hooks: Hooks) {
  "worklet";
  const cy = g.y + R;
  for (let i = 0; i < g.gm.length; i++) {
    const s = g.gm[i];
    if (!s.on) continue;
    const ahead = s.d - g.dist;
    if (ahead < -6) { s.on = false; continue; }
    if (Math.abs(ahead) < 0.75 && Math.abs(s.lane * LANE_W - g.x) < 0.8 && Math.abs(s.y + 0.2 - cy) < 0.85) {
      s.on = false;
      g.gems++;
      g.chain = g.t - g.lastGem < 0.6 ? g.chain + 1 : 0;
      g.lastGem = g.t;
      g.gemFx++;
      if (!g.quiet) playSound("pickup", { volume: 0.3, pitch: 1 + Math.min(g.chain, 10) * 0.06 });
      runOnJS(hooks.onGem)();
      if (!g.auto) runOnJS(hooks.onHud)(score(g), g.gems);
    }
  }
  if (g.sh.on) {
    const ahead = g.sh.d - g.dist;
    if (Math.abs(ahead) < 0.8 && Math.abs(g.sh.lane * LANE_W - g.x) < 0.9 && cy < 1.6) {
      g.sh.on = false;
      g.shield = true; g.shieldT = 0;
      if (!g.quiet) playSound("powerUp", { volume: 0.45 });
      if (!g.auto) haptic("success");
      runOnJS(hooks.onShield)();
    }
  }
  for (let i = 0; i < g.hz.length; i++) {
    const o = g.hz[i];
    if (!o.on) continue;
    const ahead = o.d - g.dist;
    if (Math.abs(ahead) < HURDLE_D / 2 + R * 0.75 && Math.abs(o.lane * LANE_W - g.x) < 0.55 + R * 0.6 && g.y < HURDLE_H - STEP) {
      hit(g, o, hooks);
      return;
    }
  }
  for (let i = 0; i < g.pz.length; i++) {
    const o = g.pz[i];
    if (!o.on) continue;
    const ahead = o.d - g.dist;
    if (Math.abs(ahead) < PILLAR_D / 2 + R * 0.75 && Math.abs(o.lane * LANE_W - g.x) < PILLAR_W / 2 + R * 0.6 && g.y < PILLAR_H) {
      hit(g, o, hooks);
      return;
    }
  }
}

function hit(g: Game, o: Thing, hooks: Hooks) {
  "worklet";
  g.hitFx++;
  if (g.shield) {
    // The bubble pops and takes the obstacle with it.
    g.shield = false;
    o.on = false;
    g.stop = 0.07;
    g.flash = 0.6;
    g.sq = 0.3; g.sqv = 0;
    if (!g.quiet) { playSound("boom", { volume: 0.5, pitch: 1.3 }); playSound("zap", { volume: 0.35 }); }
    if (!g.auto) haptic("heavy");
    runOnJS(hooks.onSmash)();
    return;
  }
  g.mode = 2;
  g.dead = 0;
  g.stop = 0.13;
  g.flash = 1;
  const side = g.x - o.lane * LANE_W;
  g.vx = (Math.abs(side) > 0.15 ? Math.sign(side) : (Math.random() < 0.5 ? -1 : 1)) * 1.2;
  g.vy = 7.5;
  g.vz = 3 + g.speed * 0.15;
  g.air = true;
  g.spin = -900;
  g.sq = 0.45; g.sqv = 0;
  if (!g.quiet) {
    playSound("boom", { volume: 0.7 });
    playSfx({ wave: "noise", from: 900, to: 60, duration: 0.45, crush: 5, volume: 0.45 });
  }
  if (!g.auto) haptic("error");
  runOnJS(hooks.onCrash)();
}
