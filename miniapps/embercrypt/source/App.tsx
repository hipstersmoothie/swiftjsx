// Ember Crypt: a twin-stick arena shooter in a 160 × 192 pixel crypt.
// The left stick walks the keeper, the right stick aims and throws embers
// (let go and the lantern fires at the nearest thing by itself, slower).
// Slimes hop at you, gazers spit orbs, brutes burst into mites, bats dash.
// Kill fast for a combo; waves grow until the lantern goes out.
//
// The whole game runs in the Canvas's `update` worklet on one shared object
// (game.ts); `draw` paints it (draw.ts). React only shows the title, the
// game-over card and the controls.
import { useEffect, useRef, useState, type ReactNode } from "react";
import {
  VStack, HStack, ZStack, Spacer, Button, Canvas, PixelText, Image, VirtualPad,
  useGamepad, useSharedValue, runOnJS, useSong, playSong, playSound, haptic, usePersistentState, type Song,
} from "swiftjsx";
import { C, SPRITES, TILEMAPS } from "./art";
import { newGame, stepGame } from "./game";
import { drawGame } from "./draw";

type Phase = "title" | "playing" | "over";

const TITLE_SONG: Song = {
  bpm: 96, steps: 2, tracks: [
    { instrument: "pulse", volume: 0.45, notes:
      "A4 . C5 E5 D5 . C5 B4 | A4 - - . E4 . A4 B4 | C5 . D5 E5 F5 . E5 D5 | E5 - - - - . . . |" +
      "A4 . C5 E5 D5 . C5 B4 | A4 - - . G4 . A4 B4 | C5 . B4 A4 G#4 . B4 . | A4 - - - - - . . " },
    { instrument: "triangle", volume: 0.8, notes:
      "A2 . A3 . A2 . A3 . | F2 . F3 . F2 . F3 . | D2 . D3 . D2 . D3 . | E2 . E3 . E2 . E3 . |" +
      "A2 . A3 . A2 . A3 . | F2 . F3 . F2 . F3 . | D2 . D3 . E2 . E3 . | A2 . A3 . A2 . E2 . " },
    { instrument: "drums", volume: 0.5, notes: "k . o . s . o . | k . o k s . o o " },
  ],
};

const BATTLE_SONG: Song = {
  bpm: 152, steps: 2, tracks: [
    { instrument: "pulse", volume: 0.42, notes:
      "A4 . E5 . D5 C5 B4 C5 | A4 . . . C5 . D5 . | B4 . G4 . D5 C5 B4 G4 | E5 - - - D5 - B4 - |" +
      "A5 . E5 . A5 G5 F5 E5 | F5 - - - C5 . F5 . | G5 . D5 . G5 F5 E5 D5 | E5 - - - G#5 - B5 - " },
    { instrument: "triangle", volume: 0.9, notes:
      "A2 A3 A2 A3 A2 A3 A2 A3 | F2 F3 F2 F3 F2 F3 F2 F3 | G2 G3 G2 G3 G2 G3 G2 G3 | E2 E3 E2 E3 E2 E3 G#2 G#3" },
    { instrument: "drums", volume: 0.6, notes: "k h s h k k s h | k h s h k h s s " },
  ],
};

const OVER_JINGLE: Song = { bpm: 120, steps: 2, tracks: [
  { instrument: "pulse", notes: "E5 D5 C5 B4 A4 - G#4 - A4 - - -" },
  { instrument: "triangle", notes: "A3 . G3 . F3 . E3 . A2 - - -" },
] };
const BEST_JINGLE: Song = { bpm: 150, steps: 2, tracks: [
  { instrument: "square", notes: "C5 E5 G5 C6 . G5 C6 - - -" },
  { instrument: "triangle", notes: "C3 . G3 . C4 . C3 - - -" },
  { instrument: "drums", notes: "k . s . k k s . . ." },
] };

export default function App() {
  const [phase, setPhase] = useState<Phase>("title");
  const [best, setBest] = usePersistentState("best", 0);
  const [muted, setMuted] = usePersistentState("muted", false);
  const [paused, setPaused] = useState(false);
  const [result, setResult] = useState({ score: 0, wave: 0, record: false });
  const game = useSharedValue(newGame("attract"));
  const mute = useSharedValue(muted);
  const phaseRef = useRef(phase);
  phaseRef.current = phase;

  useEffect(() => { mute.value = muted; }, [muted, mute]);
  useSong(muted ? null : phase === "playing" ? BATTLE_SONG : TITLE_SONG, { volume: phase === "playing" ? 0.32 : 0.4 });

  const start = () => {
    game.value = newGame("play");
    setPaused(false);
    setPhase("playing");
    if (!muted) playSound("select");
    haptic("medium");
  };
  const toTitle = () => {
    game.value = newGame("attract");
    setPhase("title");
  };
  const gameOver = (score: number, wave: number) => {
    const record = score > best;
    if (record) setBest(score);
    setResult({ score, wave, record });
    setPhase("over");
    if (!muted) playSong(record ? BEST_JINGLE : OVER_JINGLE, { volume: 0.5 });
  };

  const pad = useGamepad({
    onPress: (button) => {
      const now = phaseRef.current;
      if (now === "playing") { if (button === "start") setPaused((p) => !p); }
      else if (button === "a" || button === "start") start();
    },
  });

  return (
    <VStack spacing={0} frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "top" }}
      background={C.k} ignoresSafeArea={["bottom"]} preferredColorScheme="dark">
      <ZStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>
        <Canvas resolution={[160, 192]} aspectRatio={160 / 192} frame={{ maxWidth: "infinity" }}
          sprites={SPRITES} tilemaps={TILEMAPS} paused={paused}
          effect={{ type: "crt", curvature: 0.06, scanlines: 0.2, vignette: 0.25, aberration: 0.5 }}
          update={(dt) => {
            const g = game.value;
            g.muted = mute.value;
            stepGame(g, pad.value, dt);
            if (g.report) {
              g.report = false;
              runOnJS(gameOver)(g.score, g.wave);
            }
          }}
          draw={(ctx, size, time) => {
            drawGame(ctx, game.value, size.width, size.height, time);
          }} />
        {phase === "title" && <TitleCard best={best} />}
        {phase === "over" && <OverCard score={result.score} wave={result.wave} best={best} record={result.record} />}
        {paused && phase === "playing" && (
          <VStack spacing={10} padding={20} background={`${C.k}e0`} border={{ color: C.o, width: 2 }}>
            <PixelText text="PAUSED" size={32} color={C.y} outline={C.R} />
            <PixelText text="PRESS ▶ TO GO ON" size={16} color={C.w} />
          </VStack>
        )}
      </ZStack>

      <ZStack frame={{ maxWidth: "infinity", height: 268 }} background={C.d}>
        <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "top" }}>
          <VStack frame={{ maxWidth: "infinity", height: 3 }} background={C.h} />
        </VStack>
        {phase === "playing" ? (
          <ZStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>
            <HStack frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "top" }} padding={{ top: 14, horizontal: 16 }}>
              <PixelText text="← MOVE" size={16} color={C.s} />
              <Spacer />
              <SmallButton symbol={paused ? "play.fill" : "pause.fill"} label={paused ? "Resume" : "Pause"} onPress={() => setPaused(!paused)} />
              <SmallButton symbol={muted ? "speaker.slash.fill" : "speaker.wave.2.fill"} label="Sound" onPress={() => setMuted(!muted)} />
              <Spacer />
              <PixelText text="AIM →" size={16} color={C.s} />
            </HStack>
            <VirtualPad layout="twinstick" look="pixel" color={C.s} accent={C.o} size={124} padding={{ bottom: 18 }} />
          </ZStack>
        ) : (
          <VStack spacing={16} frame={{ maxWidth: "infinity", maxHeight: "infinity" }} padding={{ horizontal: 24, bottom: 20 }}>
            <PixelButton label={phase === "over" ? "PLAY AGAIN" : "PLAY"} a11y="Play" onPress={start} />
            <HStack spacing={18}>
              {phase === "over" && <SmallButton symbol="house.fill" label="Title" onPress={toTitle} />}
              <SmallButton symbol={muted ? "speaker.slash.fill" : "speaker.wave.2.fill"} label="Sound" onPress={() => setMuted(!muted)} />
            </HStack>
            <VStack spacing={6}>
              <PixelText text="LEFT STICK  MOVE" size={8} color={C.t} />
              <PixelText text="RIGHT STICK  AIM + FIRE" size={8} color={C.t} />
              <PixelText text="LET GO: THE LANTERN AIMS ITSELF" size={8} color={C.s} />
            </VStack>
          </VStack>
        )}
      </ZStack>
    </VStack>
  );
}

function TitleCard({ best }: { best: number }) {
  return (
    <VStack spacing={4} frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "top" }} padding={{ top: 52 }} allowsHitTesting={false}>
      <VStack spacing={2} padding={{ vertical: 12, horizontal: 18 }} background={`${C.k}c8`}
        initial={{ opacity: 0, y: -20 }} initialAnimation="bouncy">
        <PixelText text="EMBER" size={48} color={C.y} shadow={C.R} />
        <PixelText text="CRYPT" size={48} color={C.o} shadow={C.R} />
        <PixelText text="★ HOLD THE LIGHT ★" size={8} color={C.w} />
      </VStack>
      <Spacer />
      <VStack spacing={6} padding={{ bottom: 40 }}>
        <PixelText text={`BEST ${String(best).padStart(6, "0")}`} size={16} color={C.y} outline={C.k} />
        <PixelText text="DEMO" size={8} color={C.t} outline={C.k} keyframes={{ repeat: true, steps: [{ opacity: 0.2, duration: 0.5 }, { opacity: 1, duration: 0.5 }] }} />
      </VStack>
    </VStack>
  );
}

function OverCard({ score, wave, best, record }: { score: number; wave: number; best: number; record: boolean }) {
  return (
    <VStack spacing={10} padding={{ vertical: 18, horizontal: 22 }} background={`${C.k}e8`} border={{ color: C.R, width: 3 }}
      initial={{ opacity: 0, scale: 0.6 }} initialAnimation="bouncy">
      <PixelText text="THE LIGHT" size={24} color={C.w} outline={C.R} />
      <PixelText text="GOES OUT" size={24} color={C.w} outline={C.R} />
      <VStack spacing={2} padding={{ top: 6 }}>
        <PixelText text="SCORE" size={8} color={C.t} />
        <PixelText text={String(score).padStart(6, "0")} size={32} color={C.y} outline={C.R} />
      </VStack>
      <PixelText text={`REACHED WAVE ${wave}`} size={8} color={C.w} />
      {record ? (
        <PixelText text="★ NEW BEST ★" size={16} color={C.y} keyframes={{ repeat: true, steps: [{ scale: 1.12, duration: 0.25 }, { scale: 1, duration: 0.25 }] }} />
      ) : (
        <PixelText text={`BEST ${String(best).padStart(6, "0")}`} size={16} color={C.o} />
      )}
    </VStack>
  );
}

function PixelButton({ label, a11y, onPress }: { label: string; a11y: string; onPress: () => void }) {
  return (
    <Button onPress={onPress} pressedScale={0.94} accessibilityLabel={a11y}>
      <ZStack padding={{ horizontal: 34, vertical: 14 }} background={C.o} border={{ color: C.y, width: 3 }}
        shadow={{ radius: 0, x: 0, y: 6, color: C.R }}>
        <PixelText text={`▶ ${label}`} size={24} color={C.k} />
      </ZStack>
    </Button>
  );
}

function SmallButton({ symbol, label, onPress }: { symbol: string; label: string; onPress: () => void }): ReactNode {
  return (
    <Button onPress={onPress} pressedScale={0.9} accessibilityLabel={label}>
      <Image systemName={symbol} font={{ size: 16, weight: "bold" }} foregroundStyle={C.t}
        frame={{ width: 40, height: 36 }} background={C.f} border={{ color: C.h, width: 2 }} />
    </Button>
  );
}
