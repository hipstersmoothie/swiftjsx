import { useState } from "react";
import {
  ZStack, VStack, Button, Canvas, PixelText, VirtualPad, useGamepad, useSharedValue, runOnJS,
  useSong, playSound, haptic, usePersistentState, type Song, type ColorValue,
} from "swiftjsx";

// The whole game is two worklets on a 120×200 pixel canvas: `update` moves
// everything 60 times a second, `draw` paints it. React only shows the title
// and game-over cards; the loop tells it the score with runOnJS.
const W = 120, H = 200;
const SPRITES = {
  ship: { palette: "arcade", frames: [
    ["...7...", "..777..", "..7c7..", ".77777.", "7778777", "77.8.77", "7.....7"],
    ["...7...", "..777..", "..7c7..", ".77777.", "7778777", "77.9.77", "7..a..7"],
  ] },
  bug: { palette: "arcade", frames: [
    ["0.....0", ".0eee0.", "0e8e8e0", "0eeeee0", ".0e0e0.", "0.....0"],
    [".0...0.", ".0eee0.", "0e8e8e0", "0eeeee0", "0.0.0.0", "......."],
  ] },
};
type Game = {
  mode: "attract" | "play" | "over"; x: number; t: number; cool: number; score: number; lives: number; shake: number; flash: number;
  shots: { x: number; y: number }[];
  bugs: { x: number; y: number; vx: number; hp: number }[];
  bits: { x: number; y: number; vx: number; vy: number; life: number; c: ColorValue }[];
  stars: { x: number; y: number; s: number }[];
};
const fresh = (mode: Game["mode"]): Game => ({
  mode, x: W / 2, t: 0, cool: 0, score: 0, lives: 3, shake: 0, flash: 0, shots: [], bugs: [], bits: [],
  stars: Array.from({ length: 40 }, () => ({ x: Math.random() * W, y: Math.random() * H, s: 10 + Math.random() * 40 })),
});
const SONG: Song = { bpm: 160, tracks: [
  { instrument: "pulse", notes: "A4 . C5 . E5 . A5 - | G5 . E5 . C5 . D5 - | F4 . A4 . C5 . F5 - | E5 - - - . . . . ", volume: 0.45 },
  { instrument: "triangle", notes: "A2 - A2 - A3 - A2 - | G2 - G2 - G3 - G2 - | F2 - F2 - F3 - F2 - | E2 - E2 - E3 - E2 - " },
  { instrument: "drums", notes: "k . h k s . h . " },
] };

function burst(g: Game, x: number, y: number, n: number, c: ColorValue) {
  "worklet";
  for (let i = 0; i < n; i++) {
    const a = Math.random() * Math.PI * 2, v = 20 + Math.random() * 60;
    g.bits.push({ x, y, vx: Math.cos(a) * v, vy: Math.sin(a) * v, life: 0.3 + Math.random() * 0.4, c });
  }
}

export default function App() {
  const [phase, setPhase] = useState<"title" | "play" | "over">("title");
  const [score, setScore] = useState(0);
  const [best, setBest] = usePersistentState("best", 0);
  const game = useSharedValue<Game>(fresh("attract"));
  const pad = useGamepad();
  useSong(SONG, { volume: 0.3, playing: phase === "play" });

  const start = () => { game.value = fresh("play"); setPhase("play"); playSound("select"); };
  const over = (final: number) => {
    setScore(final);
    if (final > best) setBest(final);
    setPhase("over");
    haptic("error");
  };

  return (
    <ZStack background="#000" ignoresSafeArea>
      <Canvas resolution={[W, H]} frame={{ maxWidth: "infinity", maxHeight: "infinity" }} sprites={SPRITES}
        effect={{ type: "crt", curvature: 0.5 }}
        update={(dt) => {
          const g = game.value;
          g.t += dt;
          // Input: the pad in play, a wandering autopilot in attract mode.
          const steer = g.mode === "play" ? pad.value.x : Math.sin(g.t * 1.3) * 0.8;
          const fire = g.mode === "play" ? true : g.mode === "attract";
          if (g.mode !== "over") g.x = Math.max(4, Math.min(W - 4, g.x + steer * 80 * dt));
          g.cool -= dt;
          if (fire && g.cool <= 0 && g.mode !== "over") {
            g.shots.push({ x: g.x, y: H - 20 });
            g.cool = 0.18;
            if (g.mode === "play") playSound("shoot", { volume: 0.25 });
          }
          for (const s of g.shots) s.y -= 160 * dt;
          g.shots = g.shots.filter((s) => s.y > -4);
          // Waves: faster and more often as the score climbs.
          if (Math.random() < dt * (0.8 + g.score / 400)) g.bugs.push({ x: 8 + Math.random() * (W - 16), y: -6, vx: (Math.random() - 0.5) * 30, hp: 2 });
          for (const b of g.bugs) {
            b.y += (18 + g.score / 40) * dt;
            b.x += b.vx * dt;
            if (b.x < 4 || b.x > W - 4) b.vx = -b.vx;
            for (const s of g.shots) {
              if (Math.abs(s.x - b.x) < 4 && Math.abs(s.y - b.y) < 4) {
                s.y = -10; b.hp -= 1;
                burst(g, b.x, b.y, 3, "#fff1e8");
                if (b.hp <= 0) {
                  burst(g, b.x, b.y, 12, "#ff77a8");
                  g.score += 10; g.shake = 0.15;
                  if (g.mode === "play") playSound("boom", { volume: 0.4, pitch: 0.9 + Math.random() * 0.3 });
                }
              }
            }
            // Reaching the ship's line costs a life.
            if (b.y > H - 22 && b.hp > 0) {
              b.hp = 0;
              burst(g, b.x, b.y, 16, "#ffa300");
              if (g.mode === "play") {
                g.lives -= 1; g.shake = 0.35; g.flash = 0.1;
                playSound("hurt");
                if (g.lives <= 0) { g.mode = "over"; burst(g, g.x, H - 16, 40, "#29adff"); runOnJS(over)(g.score); }
              }
            }
          }
          g.bugs = g.bugs.filter((b) => b.hp > 0 && b.y < H + 8);
          for (const p of g.bits) { p.x += p.vx * dt; p.y += p.vy * dt; p.life -= dt; }
          g.bits = g.bits.filter((p) => p.life > 0);
          for (const s of g.stars) { s.y += s.s * dt; if (s.y > H) { s.y = 0; s.x = Math.random() * W; } }
          g.shake = Math.max(0, g.shake - dt);
          g.flash = Math.max(0, g.flash - dt);
        }}
        draw={(ctx) => {
          const g = game.value;
          ctx.fillStyle = g.flash > 0 ? "#7e2553" : "#0b0d1f";
          ctx.fillRect(0, 0, W, H);
          ctx.save();
          if (g.shake > 0) ctx.translate(Math.round((Math.random() - 0.5) * 6 * g.shake / 0.35), Math.round((Math.random() - 0.5) * 6 * g.shake / 0.35));
          for (const s of g.stars) { ctx.fillStyle = s.s > 35 ? "#c2c3c7" : "#5f574f"; ctx.fillRect(Math.round(s.x), Math.round(s.y), 1, 1); }
          for (const b of g.bugs) ctx.drawSprite("bug", Math.round(b.x), Math.round(b.y), { frame: Math.floor(g.t * 4) % 2 });
          ctx.fillStyle = "#ffec27";
          for (const s of g.shots) ctx.fillRect(Math.round(s.x), Math.round(s.y), 1, 3);
          for (const p of g.bits) { ctx.fillStyle = p.c; ctx.fillRect(Math.round(p.x), Math.round(p.y), 1, 1); }
          if (g.mode !== "over") ctx.drawSprite("ship", Math.round(g.x), H - 14, { frame: Math.floor(g.t * 10) % 2 });
          ctx.restore();
          if (g.mode === "play") {
            ctx.font = "8px pixel"; ctx.textShadow = "#000";
            ctx.fillStyle = "#fff1e8"; ctx.fillText(`${g.score}`, 3, 10);
            ctx.fillStyle = "#ff004d"; ctx.textAlign = "right"; ctx.fillText("♥".repeat(Math.max(0, g.lives)), W - 3, 10);
          }
        }}
      />
      {phase !== "play" && (
        <VStack spacing={18} padding={24} background="#000000/60" cornerRadius={6}>
          <PixelText text={phase === "over" ? "GAME OVER" : "BUG BLASTER"} size={32} color="#ffec27" shadow="#ab5236" />
          {phase === "over" && <PixelText text={`SCORE ${score}`} size={16} color="white" />}
          <PixelText text={`BEST ${best}`} size={16} color="#c2c3c7" />
          <Button title={phase === "over" ? "Play again" : "Play"} buttonStyle="borderedProminent" tint="#ff004d" onPress={start} />
        </VStack>
      )}
      {phase === "play" && <VirtualPad layout="joystick" buttons={[]} look="pixel" />}
    </ZStack>
  );
}
