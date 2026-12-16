// Pulsar: a neon vector arcade shooter. Your ship rides a ring around a
// pulsing core and fires outward on its own; steer it (drag anywhere, the
// stick, or the arrow keys) to meet the geometric swarm before it reaches the
// core. Kills chain into multipliers, the chain charges a NOVA that clears the
// screen. The title screen plays itself.
import { useState } from "react";
import {
  ZStack, VStack, HStack, Text, Button, Image, Spacer, Canvas, VirtualPad,
  useGamepad, useSharedValue, useSong, runOnJS, usePersistentState, playSfx, haptic, type Song,
} from "swiftjsx";
import { newGame, resetGame, step, type Game } from "./game";
import { drawGame, FONT } from "./draw";

type Phase = "title" | "playing" | "over";

// A driving synthwave loop in A minor (Am F C G): saw bass in octaves, a pulse arpeggio, a lead that enters on the second pass.
const REST = ". . . . . . . . . . . . . . . . ";
const PLAY_SONG: Song = {
  bpm: 124,
  tracks: [
    { instrument: "saw", volume: 0.5, notes:
      "A2 A3 A2 A3 A2 A3 A2 A3 A2 A3 A2 A3 A2 A3 A2 A3 | F2 F3 F2 F3 F2 F3 F2 F3 F2 F3 F2 F3 F2 F3 F2 F3 | " +
      "C3 C4 C3 C4 C3 C4 C3 C4 C3 C4 C3 C4 C3 C4 C3 C4 | G2 G3 G2 G3 G2 G3 G2 G3 G2 G3 G2 G3 G2 G3 G2 G3 " },
    { instrument: "pulse", volume: 0.32, notes:
      "A4 C5 E5 A5 E5 C5 A4 C5 E5 A5 E5 C5 A4 C5 E5 C5 | F4 A4 C5 F5 C5 A4 F4 A4 C5 F5 C5 A4 F4 A4 C5 A4 | " +
      "C5 E5 G5 C6 G5 E5 C5 E5 G5 C6 G5 E5 C5 E5 G5 E5 | G4 B4 D5 G5 D5 B4 G4 B4 D5 G5 D5 B4 G4 B4 D5 B4 " },
    { instrument: "square", volume: 0.42, notes:
      REST + REST + REST + REST +
      "E5 - - - A5 - - - G5 - E5 - D5 - C5 - | C5 - - - A4 - - - C5 - D5 - E5 - - - | " +
      "G5 - - - E5 - - - D5 - C5 - D5 - E5 - | D5 - - - B4 - - - D5 - - - . . . . " },
    { instrument: "drums", volume: 0.8, notes: "k . h . s . h k k . h . s . h h " },
  ],
};
// The title: just the bass and the arpeggio, softer.
const TITLE_SONG: Song = { bpm: 124, tracks: [PLAY_SONG.tracks[0], PLAY_SONG.tracks[1], { instrument: "drums", volume: 0.5, notes: "k . o . . . o . k . o . . . o o " }] };

const INK = "#3df5ff", PINK = "#ff2bd6";

export default function App() {
  const [phase, setPhase] = useState<Phase>("title");
  const [best, setBest] = usePersistentState("best", 0);
  const [muted, setMuted] = usePersistentState("muted", false);
  const [result, setResult] = useState({ score: 0, wave: 1, record: false });
  const [runs, setRuns] = useState(0);
  /** Full screen (under the status bar) or in a sheet: where the top HUD row sits. */
  const [tall, setTall] = useState(true);

  const game = useSharedValue<Game>(newGame(0));
  /** JS → game: a new `start` number begins a run; `title` goes back to attract. */
  const ctl = useSharedValue({ start: 0, title: 0, muted });

  useSong(phase === "playing" ? PLAY_SONG : TITLE_SONG, { volume: phase === "over" ? 0.25 : 0.45, playing: !muted });

  const start = () => {
    const n = runs + 1;
    setRuns(n);
    ctl.value = { start: n, title: ctl.value.title, muted };
    setPhase("playing");
    if (!muted) playSfx({ wave: "saw", from: 110, to: 880, duration: 0.45, volume: 0.4 });
    haptic("medium");
  };
  const toTitle = () => {
    ctl.value = { start: ctl.value.start, title: ctl.value.title + 1, muted };
    setPhase("title");
  };
  const toggleMute = () => {
    const next = !muted;
    setMuted(next);
    ctl.value = { ...ctl.value, muted: next };
  };
  const onOver = (score: number, wave: number) => {
    const record = score > best;
    if (record) setBest(score);
    setResult({ score, wave, record });
    setPhase("over");
    if (!muted) playSfx({ wave: "triangle", from: "E4", arpeggio: record ? [0, 4, 7, 12] : [0, -3, -5, -12], arpeggioRate: 0.14, duration: 0.7, volume: 0.4 });
  };

  const pad = useGamepad({
    onPress: (b) => {
      if (phase === "title" && (b === "a" || b === "start")) start();
      else if (phase === "over" && (b === "a" || b === "start")) start();
    },
  });

  return (
    <ZStack background="#020108" ignoresSafeArea preferredColorScheme="dark" statusBarHidden persistentSystemOverlays="hidden"
      interactiveDismissDisabled={phase === "playing"} onLayout={(s) => setTall(s.height > 840)}>
      <Canvas
        frame={{ maxWidth: "infinity", maxHeight: "infinity" }}
        ignoresSafeArea
        effect={[{ type: "bloom", radius: 4, intensity: 0.9, threshold: 0.35 }, { type: "scanlines", intensity: 0.12, spacing: 3 }]}
        dragMinimumDistance={0}
        onDrag={(e) => {
          "worklet";
          const g = game.value;
          g.touchOn = true;
          g.tx = e.localLocation.x;
          g.ty = e.localLocation.y;
        }}
        onDragEnd={() => {
          "worklet";
          game.value.touchOn = false;
        }}
        update={(dt, _time, size) => {
          const g = game.value;
          const c = ctl.value;
          g.muted = c.muted;
          if (c.start !== g.started) {
            resetGame(g, 1);
            g.started = c.start;
          } else if (c.title !== g.titleN) {
            resetGame(g, 0);
          }
          g.titleN = c.title;
          step(g, pad.value, dt, size);
          if (g.over) {
            g.over = false;
            runOnJS(onOver)(g.score, g.wave);
          }
        }}
        draw={(ctx, size, time) => {
          drawGame(ctx, game.value, FONT, size, time);
        }}
      />

      {phase === "playing" && (
        <VirtualPad layout="joystick" look="neon" buttons={["a"]} labels={{ a: "NOVA" }} color={INK} accent={PINK} size={116} opacity={0.85} />
      )}

      {/* Mute, top right. */}
      <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "topTrailing" }} padding={{ top: tall ? 58 : 18, trailing: 16 }} ignoresSafeArea>
        <Button onPress={toggleMute} pressedScale={0.88} accessibilityLabel={muted ? "Sound on" : "Mute"}>
          <Image systemName={muted ? "speaker.slash.fill" : "speaker.wave.2.fill"} font={{ size: 15, weight: "bold" }}
            foregroundStyle={muted ? "white/40" : INK} frame={{ width: 38, height: 38 }}
            background="#3df5ff14" cornerRadius="capsule" border={{ color: "#3df5ff55", width: 1 }} />
        </Button>
      </VStack>

      {phase === "title" && (
        <VStack spacing={14} frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "bottom" }} padding={{ bottom: 58, horizontal: 24 }}>
          <NeonButton title="Play" onPress={start} />
          <Text font={{ size: 13, weight: "semibold", design: "monospaced" }} foregroundStyle="white/70" textAlignment="center">
            DRAG ANYWHERE TO ORBIT · AUTO-FIRE{"\n"}CHAIN KILLS TO CHARGE THE NOVA
          </Text>
          {best > 0 && (
            <Text font={{ size: 15, weight: "bold", design: "monospaced" }} foregroundStyle={PINK} shadow={{ color: PINK, radius: 8 }}>
              {`BEST ${best}`}
            </Text>
          )}
        </VStack>
      )}

      {phase === "over" && (
        <VStack spacing={10} frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "bottom" }} padding={{ bottom: 70, horizontal: 24 }}
          initial={{ opacity: 0, y: 30 }} initialAnimation="bouncy">
          <Text font={{ size: 13, weight: "bold", design: "monospaced" }} foregroundStyle="white/60">{`REACHED WAVE ${result.wave}`}</Text>
          <Text font={{ size: 56, weight: "black", design: "monospaced" }} foregroundStyle="white" shadow={{ color: INK, radius: 14 }}
            monospacedDigit contentTransition="numericText">{String(result.score)}</Text>
          {result.record ? (
            <Text font={{ size: 17, weight: "heavy", design: "monospaced" }} foregroundStyle={PINK} shadow={{ color: PINK, radius: 10 }}
              textEffect={{ type: "shimmer" }}>NEW BEST</Text>
          ) : (
            <Text font={{ size: 15, weight: "bold", design: "monospaced" }} foregroundStyle={PINK}>{`BEST ${best}`}</Text>
          )}
          <Spacer frame={{ height: 8 }} />
          <NeonButton title="Retry" onPress={start} />
          <Button onPress={toTitle}>
            <Text font={{ size: 14, weight: "semibold", design: "monospaced" }} foregroundStyle="white/60" padding={8}>TITLE</Text>
          </Button>
        </VStack>
      )}
    </ZStack>
  );
}

function NeonButton({ title, onPress }: { title: string; onPress: () => void }) {
  return (
    <Button onPress={onPress} pressedScale={0.94} accessibilityLabel={title}>
      <HStack spacing={10} padding={{ horizontal: 44, vertical: 15 }} background="#ff2bd61f" cornerRadius="capsule"
        border={{ color: PINK, width: 2 }} shadow={{ color: PINK, radius: 14 }}>
        <Image systemName="play.fill" foregroundStyle="white" font={{ size: 16, weight: "bold" }} />
        <Text font={{ size: 20, weight: "heavy", design: "monospaced" }} foregroundStyle="white" kerning={3}>{title.toUpperCase()}</Text>
      </HStack>
    </Button>
  );
}
