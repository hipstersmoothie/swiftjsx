import { useState } from "react";
import {
  VStack, ZStack, Button, Scene2D, Sprite, Shape2D, TileMap2D, Particles2D, PixelText, VirtualPad,
  useSong, playSound, haptic, usePersistentState, type PixelArt, type Song,
} from "swiftjsx";

// Pixel art: each character is a palette color ("arcade": 0 black, 7 white, 8 red,
// a yellow, c blue, f peach…), "." is clear. Frames animate.
const HERO: PixelArt = { palette: "arcade", frames: [
  ["..0000..", ".088880.", ".0f1f10.", ".0ffff0.", "..0cc0..", ".0cccc0.", "..0..0..", ".00..00."], // stand
  ["..0000..", ".088880.", ".0f1f10.", ".0ffff0.", "..0cc0..", ".0cccc0.", "..0.00..", "..00...."], // step
  ["..0000..", ".088880.", ".0f1f10.", "00ffff00", "..0cc0..", ".0cccc0.", ".00..00.", "........"], // jump
] };
const COIN: PixelArt = { palette: "arcade", frames: [
  ["..00..", ".0aa0.", "0a9aa0", "0a9aa0", ".0aa0.", "..00.."],
  ["..00..", "..0a0.", "..0a0.", "..0a0.", "..0a0.", "..00.."],
] };
const FLAG_ART: PixelArt = { palette: "arcade", frames: [
  ["0888....", "08888...", "088888..", "0888....", "0.......", "0.......", "0.......", "0......."],
  ["088.....", "08888...", "0888888.", "08......", "0.......", "0.......", "0.......", "0......."],
] };
const BRICK: PixelArt = { palette: "arcade", pixels: ["44444445", "44444445", "55555555", "44454444", "44454444", "55555555", "44444445", "55555555"] };
const GRASS: PixelArt = { palette: "arcade", pixels: ["3b3b3b3b", "33333333", "44444445", "44444445", "55555555", "44454444", "44454444", "55555555"] };

// The level: # brick, = grass (both solid), ^ spikes, o coin, F the flag.
const LEVEL = [
  "................................................",
  "................................................",
  "..................o.o...........................",
  "................=====..........o.o.o............",
  "......o.o...................=======.........F...",
  ".....=====.......................#......=====...",
  "..............o.......o..........#..............",
  "============..==========^^=========...==========",
  "############..#####################...##########",
  "############..#####################...##########",
  "############..#####################...##########",
  "############..#####################...##########",
  "############..#####################...##########",
  "############..#####################...##########",
];
const TILE = 24; // 8 art pixels × pixelScale 3
const COINS = LEVEL.flatMap((row, y) => [...row].flatMap((ch, x) => (ch === "o" ? [{ id: `${x}-${y}`, x: x * TILE + 12, y: y * TILE + 12 }] : [])));
const FLAG = LEVEL.flatMap((row, y) => [...row].flatMap((ch, x) => (ch === "F" ? [{ x: x * TILE + 12, y: y * TILE + 12 }] : [])))[0];
const TOP = 160; // where the level starts on screen

const SONG: Song = { bpm: 150, tracks: [
  { instrument: "pulse", notes: "E5 - G5 - C6 - G5 - | A5 - F5 - D5 - F5 - | E5 - G5 - C6 - E6 - | D6 - B5 - G5 - - - ", volume: 0.5 },
  { instrument: "triangle", notes: "C3 - C4 - C3 - C4 - | F2 - F3 - F2 - F3 - | C3 - C4 - C3 - C4 - | G2 - G3 - G2 - G3 - " },
  { instrument: "drums", notes: "k . h . s . h . " },
] };

export default function App() {
  const [phase, setPhase] = useState<"title" | "playing" | "won">("title");
  const [run, setRun] = useState(0); // a new run remounts the level
  const [coins, setCoins] = useState<string[]>([]);
  const [hits, setHits] = useState(0);
  const [started, setStarted] = useState(0);
  const [time, setTime] = useState(0);
  const [best, setBest] = usePersistentState("bestTime", 0);
  useSong(SONG, { volume: 0.35, playing: phase === "playing" });

  const start = () => { setCoins([]); setRun(run + 1); setStarted(Date.now()); setPhase("playing"); playSound("select"); };
  const touch = (other: { name: string | null }) => {
    if (other.name?.startsWith("coin:")) {
      const id = other.name.slice(5);
      if (!coins.includes(id)) { setCoins([...coins, id]); playSound("pickup"); }
    } else if (other.name === "spikes" || other.name === "pit") {
      playSound("hurt"); haptic("heavy"); setHits(hits + 1);
      setRun(run + 1); // back to the start
    } else if (other.name === "flag" && phase === "playing") {
      const seconds = Math.round((Date.now() - started) / 100) / 10;
      setTime(seconds);
      if (!best || seconds < best) setBest(seconds);
      playSound("win"); haptic("success"); setPhase("won");
    }
  };

  return (
    <VStack spacing={0} background="#1d2b53" ignoresSafeArea>
      <ZStack>
        <Scene2D key={run} frame={{ maxWidth: "infinity", maxHeight: "infinity" }} background="#29adff" pixelScale={3}
          camera={{ follow: "hero" }} shake={hits} post="crt">
          <TileMap2D position={[0, TOP]} tiles={LEVEL.map((r) => r.replace(/[oF]/g, "."))}
            legend={{ "#": { art: BRICK, solid: true }, "=": { art: GRASS, solid: true }, "^": { color: "#c2c3c7", sensor: true, name: "spikes" } }} />
          <Sprite name="hero" art={HERO} position={[40, TOP]} zIndex={2} onContact={touch}
            control={{ mode: "platformer", speed: 150, jump: 430, enabled: phase === "playing", animations: { idle: [0], run: [0, 1], jump: [2], fall: [2] } }} />
          {COINS.filter((c) => !coins.includes(c.id)).map((c) => (
            <Sprite key={c.id} name={`coin:${c.id}`} art={COIN} fps={6} position={[c.x, TOP + c.y]} physics={{ mode: "static", sensor: true }} />
          ))}
          <Sprite name="flag" art={FLAG_ART} fps={4} position={[FLAG.x, TOP + FLAG.y]} physics={{ mode: "static", sensor: true }} />
          {/* Falling off the level. */}
          <Shape2D name="pit" shape="rect" color="clear" size={[LEVEL[0].length * TILE, 20]} position={[LEVEL[0].length * TILE / 2, TOP + LEVEL.length * TILE + 60]} physics={{ mode: "static", sensor: true }} />
          <Particles2D preset="sparkles" pixel position={[FLAG.x, TOP + FLAG.y]} birthRate={8} />
        </Scene2D>
        <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "top" }} padding={{ top: 60 }} spacing={8} allowsHitTesting={phase !== "playing"}>
          {phase === "playing" ? (
            <PixelText text={`★ ${coins.length}/${COINS.length}`} size={16} color="#ffec27" shadow="#000" />
          ) : (
            <VStack spacing={14} padding={24} background="#000000/70" cornerRadius={8}>
              <PixelText text={phase === "won" ? "LEVEL CLEAR!" : "PIXEL HOP"} size={32} color="#ffec27" shadow="#ab5236" />
              {phase === "won" && <PixelText text={`TIME ${time}S  ★ ${coins.length}`} size={16} color="white" />}
              <PixelText text={best ? `BEST ${best}S` : "REACH THE FLAG"} size={16} color="#c2c3c7" />
              <Button title={phase === "won" ? "Play again" : "Play"} buttonStyle="borderedProminent" tint="#ff004d" onPress={start} />
            </VStack>
          )}
        </VStack>
      </ZStack>
      <VirtualPad layout="dpad" buttons={["a"]} labels={{ a: "JUMP" }} look="pixel" frame={{ height: 190 }} />
    </VStack>
  );
}
