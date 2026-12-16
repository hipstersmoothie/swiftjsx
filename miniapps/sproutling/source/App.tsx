// Sproutling: a tiny 8-bit platformer. Pip the seedling runs and hops through
// three stages (a meadow, the caves, the sunset treetops), stomps beetles and
// moths, dodges thistles and thorns, gathers sun seeds, and wakes the great
// flower at the end of each stage. Three lives, checkpoints, a clock that
// counts into the score. Before a game the first stage plays itself.
//
// It's a <Canvas> at 144×192 pixels: the whole game runs in its `update`
// worklet (fixed 60 steps a second, on the main thread) and `draw` paints it.
import { useCallback, useState } from "react";
import {
  VStack, HStack, ZStack, Spacer, Button, Image, Canvas, PixelText, VirtualPad,
  useGamepad, useSharedValue, useSong, usePersistentState, runOnJS, playSound, haptic,
} from "swiftjsx";
import { SPRITES } from "./art";
import { TILEMAPS } from "./levels";
import { SONGS } from "./music";
import { VW, VH, newGame, step, type Ev } from "./game";
import { drawGame } from "./draw";

type Phase = "title" | "playing" | "over";

const INK = "#17111f";

export default function App() {
  const [phase, setPhase] = useState<Phase>("title");
  const [best, setBest] = usePersistentState("best", 0);
  const [muted, setMuted] = usePersistentState("muted", false);
  const [song, setSong] = useState<string | null>("meadow");
  const [result, setResult] = useState<{ score: number; win: boolean; record: boolean } | null>(null);
  const [first] = useState(() => newGame(true, false));
  const game = useSharedValue(first);

  useSong(song ? SONGS[song] : null, { volume: 0.42, playing: !muted });

  const start = useCallback(() => {
    game.set(newGame(false, muted));
    setResult(null);
    setSong(null);
    setPhase("playing");
    if (!muted) playSound("select", { volume: 0.6 });
    haptic("medium");
  }, [muted]);

  const toTitle = useCallback(() => {
    game.set(newGame(true, muted));
    setResult(null);
    setSong("meadow");
    setPhase("title");
  }, [muted]);

  const pad = useGamepad({
    onPress: (button) => {
      if (button !== "a" && button !== "start") return;
      if (phase === "title") start();
      else if (phase === "over" && result) start();
    },
  });

  const onEvents = useCallback((events: Ev[]) => {
    for (const e of events) {
      if (e.t === "song") setSong(e.v ?? null);
      if (e.t === "over") {
        const score = e.score ?? 0;
        const record = score > best;
        if (record) setBest(score);
        // A beat for the card to land before the buttons show.
        setTimeout(() => {
          setResult({ score, win: !!e.win, record });
          setPhase("over");
        }, 1400);
      }
    }
  }, [best]);

  const soundButton = (
    <Button onPress={() => setMuted(!muted)} pressedScale={0.9} accessibilityLabel={muted ? "Sound off" : "Sound on"}>
      <HStack spacing={6} padding={{ horizontal: 10, vertical: 7 }} background="#2e2547" cornerRadius={4}>
        <Image systemName={muted ? "speaker.slash.fill" : "speaker.wave.2.fill"} foregroundStyle={muted ? "#8b79b9" : "#fff3d6"} font={{ size: 11 }} />
        <PixelText text={muted ? "SOUND OFF" : "SOUND ON"} size={8} color={muted ? "#8b79b9" : "#fff3d6"} />
      </HStack>
    </Button>
  );

  return (
    <VStack spacing={0} frame={{ maxWidth: "infinity", maxHeight: "infinity" }} background={INK} preferredColorScheme="dark">
      {/* The CRT effect paints black past the canvas's edges: the rounded frame clips it. */}
      <VStack padding={{ horizontal: 8, top: 4 }} frame={{ maxHeight: "infinity" }}>
      <ZStack aspectRatio={VW / VH} frame={{ maxWidth: "infinity" }} cornerRadius={6} border={{ color: "#2e2547", width: 2 }}>
        <Canvas
          resolution={[VW, VH]}
          frame={{ maxWidth: "infinity", maxHeight: "infinity" }}
          sprites={SPRITES}
          tilemaps={TILEMAPS}
          effect={{ type: "crt", curvature: 0.12, scanlines: 0.25, vignette: 0.35, aberration: 0.7 }}
          update={(dt) => {
            const g = game.value;
            g.mute = muted;
            const p = pad.value;
            step(g, dt, p.x, p.y, p.a);
            if (g.ev.length > 0) {
              const events = g.ev.splice(0, g.ev.length);
              runOnJS(onEvents)(events);
            }
          }}
          draw={(ctx, _size, time) => {
            drawGame(ctx, game.value, best, time);
          }}
        />
      </ZStack>
      </VStack>

      <ZStack frame={{ maxWidth: "infinity", height: 250 }}>
        <VirtualPad layout="dpad" buttons={["a"]} labels={{ a: "JUMP" }} look="pixel" color="#4c3e70" accent="#a9e060"
          frame={{ maxWidth: "infinity", maxHeight: "infinity" }} />
        <VStack spacing={12} frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "top" }} padding={{ top: 14 }}>
          {phase === "title" && <PixelButton label="Play" text="▶ PLAY" onPress={start} />}
          {phase === "over" && result && <PixelButton label="Play again" text="▶ AGAIN" onPress={start} />}
          <HStack spacing={10}>
            {soundButton}
            {phase === "over" && result && (
              <Button onPress={toTitle} accessibilityLabel="Title" pressedScale={0.9}>
                <PixelText text="TITLE" size={8} color="#fff3d6" padding={{ horizontal: 12, vertical: 9 }} background="#2e2547" cornerRadius={4} />
              </Button>
            )}
          </HStack>
        </VStack>
      </ZStack>
    </VStack>
  );
}

function PixelButton({ label, text, onPress }: { label: string; text: string; onPress: () => void }) {
  return (
    <Button onPress={onPress} pressedScale={0.92} accessibilityLabel={label}>
      <VStack shadow={{ radius: 0, x: 4, y: 4, color: "#2b6a48" }}>
        <PixelText text={text} size={16} color={INK} padding={{ horizontal: 18, vertical: 10 }} background="#a9e060"
          border={{ color: INK, width: 3 }} />
      </VStack>
    </Button>
  );
}
