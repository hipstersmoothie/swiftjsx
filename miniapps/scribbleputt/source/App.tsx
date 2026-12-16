// Scribble Putt: mini-golf doodled in the margins of a notebook. Drag back
// from anywhere to aim Dot, let go to putt. Each hole has a par and a little
// ink (par + 2 strokes); sink it at par or better for three stars.
import { memo, useCallback, useRef, useState, type ReactNode } from "react";
import {
  ZStack, VStack, HStack, AbsoluteStack, RoundedRectangle, Background, Text, Button, Image, Spacer, Canvas,
  useSharedValue, useGamepad, useSong, usePersistentState, runOnJS, playSfx, playNote, haptic, playSong,
  type Song, type ColorValue, type SharedValue, type Gamepad,
} from "swiftjsx";
import { LEVELS } from "./levels";
import { W, H, type Level } from "./physics";
import { drawPaper, drawDoodles, drawCourse, drawProps, drawBall, drawAim, drawTrail, drawParticles, INK, PAPER, RED, GRASS, ORANGE, YELLOW, PURPLE, WATER, PINK } from "./draw";
import {
  newGame, tick, MODE_IDLE, MODE_SINK, MODE_DONE, MODE_SPLASH,
  OUT_SHOT, OUT_SUNK, OUT_PENALTY, OUT_NOINK, OUT_POP, type Control, type Game,
} from "./game";

const HAND = "Noteworthy-Bold";
const MARKER = "MarkerFelt-Wide";

// Demo shots for the title screen (found by playing the holes on a Mac).
const ATTRACT = [4, 9, 8, 10];

const SONG: Song = {
  bpm: 96,
  tracks: [
    {
      instrument: "marimba", volume: 0.55,
      notes: "E5 . G5 . A5 . G5 . E5 . D5 . C5 . . . | C5 . E5 . A5 . G5 . E5 - - . . . . . | F5 . A5 . C6 . A5 . G5 . F5 . E5 . . . | D5 . E5 . G5 - - . D5 . . . . . . . |" +
        "E5 . G5 . C6 . B5 . G5 . E5 . G5 . . . | A5 . G5 . E5 . C5 . E5 - - . . . . . | F5 . E5 . D5 . F5 . A5 . G5 . F5 . . . | D5 . . . G4 . B4 . C5 - - - . . . . |",
    },
    {
      instrument: "pluck", volume: 0.5,
      notes: "C3 - - . . . G2 . C3 - - . E3 . G2 . | A2 - - . . . E3 . A2 - - . C3 . E3 . | F2 - - . . . C3 . F2 - - . A2 . C3 . | G2 - - . . . D3 . G2 - - . B2 . D3 . |",
    },
    {
      instrument: "piano", volume: 0.18,
      notes: "C4+E4+G4 - - - - - - - . . . . . . . . | A3+C4+E4 - - - - - - - . . . . . . . . | F3+A3+C4 - - - - - - - . . . . . . . . | G3+B3+D4 - - - - - - - . . . . . . . . |",
    },
    { instrument: "drums", volume: 0.25, notes: "o . . . h . . . o . . . h . o . " },
  ],
};

const WORDS: { text: string; color: ColorValue }[] = [
  { text: "boing!", color: RED },
  { text: "splash! +1", color: WATER },
  { text: "zoom!", color: ORANGE },
  { text: "whoosh!", color: PURPLE },
  { text: "ooh, the lip!", color: INK },
  { text: "thwack!", color: INK },
];

const NOTE_COLORS: ColorValue[] = ["#fff3a6", "#ffd6de", "#d4ecff", "#dff5cf", "#ecdcff", "#ffe2c2"];

type Screen = "title" | "levels" | "play";

type Result = { kind: "sunk" | "out"; strokes: number; best: boolean } | null;
type Pop = { id: number; x: number; y: number; word: number; tilt: number };

function stars(strokes: number | undefined, par: number) {
  if (!strokes) return 0;
  return strokes <= par ? 3 : strokes === par + 1 ? 2 : 1;
}

function scratch() {
  playSfx({ wave: "noise", from: 5200, to: 2400, duration: 0.07, volume: 0.3 });
}

export default function App() {
  const [screen, setScreen] = useState<Screen>("title");
  const [levelIdx, setLevelIdx] = useState(0);
  const [strokes, setStrokes] = useState(0);
  const [result, setResult] = useState<Result>(null);
  const [pops, setPops] = useState<Pop[]>([]);
  const [best, setBest] = usePersistentState<Record<string, number>>("best", {});
  const [muted, setMuted] = usePersistentState("muted", false);
  const nextPop = useRef(1);

  const game = useSharedValue(newGame());
  const ctl = useSharedValue<Control>({ n: 0, level: null, attract: ATTRACT.map((i) => LEVELS[i]), muted, top: 250, bottom: 215 });
  const pad = useGamepad({
    onPress: (b) => {
      if ((b === "start" || b === "a") && screen === "title") play(firstOpen());
      if (b === "a" && result) result.kind === "sunk" && levelIdx < LEVELS.length - 1 ? play(levelIdx + 1) : play(levelIdx);
    },
  });
  useSong(SONG, { volume: 0.32, playing: !muted });

  const send = (patch: Partial<Control>) => {
    const c = ctl.get();
    ctl.set({ ...c, ...patch, muted, n: patch.level !== undefined || patch.attract !== undefined ? c.n + 1 : c.n });
  };

  const total = LEVELS.reduce((sum, L, i) => sum + stars(best[i], L.par), 0);
  const firstOpen = () => {
    const i = LEVELS.findIndex((_, k) => !best[k]);
    return i < 0 ? 0 : i;
  };

  function play(i: number) {
    setLevelIdx(i);
    setStrokes(0);
    setResult(null);
    setScreen("play");
    send({ level: LEVELS[i], attract: [], top: 112, bottom: 60 });
    if (!muted) { scratch(); playNote(67, { instrument: "marimba", volume: 0.5 }); }
    haptic("light");
  }
  function toTitle() {
    setScreen("title");
    setResult(null);
    send({ level: null, attract: ATTRACT.map((i) => LEVELS[i]), top: 250, bottom: 215 });
    if (!muted) scratch();
  }
  function toLevels() {
    setScreen("levels");
    setResult(null);
    send({ top: -1 });
    if (!muted) scratch();
  }
  function toggleMute() {
    const m = !muted;
    setMuted(m);
    ctl.set({ ...ctl.get(), muted: m });
  }

  // Events from the game step (on the main thread) arrive here.
  const handler = useRef<(type: number, a: number, b: number, c: number) => void>(() => {});
  handler.current = (type, a, b, c) => {
    if (type === OUT_SHOT || type === OUT_PENALTY) setStrokes(a);
    if (type === OUT_POP) {
      const id = nextPop.current++;
      setPops((all) => [...all.slice(-4), { id, x: a, y: b, word: c, tilt: Math.random() * 16 - 8 }]);
      setTimeout(() => setPops((all) => all.filter((p) => p.id !== id)), 900);
    }
    if (type === OUT_SUNK) {
      setStrokes(a);
      const prev = best[levelIdx];
      const isBest = !prev || a < prev;
      if (isBest) setBest({ ...best, [levelIdx]: a });
      setTimeout(() => {
        setResult({ kind: "sunk", strokes: a, best: isBest && !!prev });
        if (!muted && a <= LEVELS[levelIdx].par) {
          playSong({ bpm: 140, loop: false, tracks: [{ instrument: "bell", notes: "C6 E6 G6 C7 - - - -" }] }, { volume: 0.25 });
        }
      }, 650);
    }
    if (type === OUT_NOINK) setTimeout(() => setResult({ kind: "out", strokes: a, best: false }), 500);
  };
  const onOut = useCallback((type: number, a: number, b: number, c: number) => handler.current(type, a, b, c), []);

  const L = LEVELS[levelIdx];
  const playing = screen === "play";

  return (
    <ZStack background={PAPER} ignoresSafeArea preferredColorScheme="light" frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>
      <GameCanvas game={game} ctl={ctl} pad={pad} onOut={onOut} />

      {/* Words that pop out of the page ("boing!"). */}
      <AbsoluteStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }} allowsHitTesting={false}>
        {pops.map((p) => (
          <Text key={p.id} position={{ x: p.x, y: p.y, anchor: "center" }} font={{ name: HAND, size: 20 }} foregroundStyle={WORDS[p.word].color}
            rotation={p.tilt} initial={{ scale: 0.2, opacity: 0, y: 8 }} initialAnimation={{ type: "spring", bounce: 0.6, duration: 0.35 }}>
            {WORDS[p.word].text}
          </Text>
        ))}
      </AbsoluteStack>

      {screen === "title" && (
        <TitleScreen total={total} max={LEVELS.length * 3} muted={muted} onMute={toggleMute}
          onPlay={() => play(firstOpen())} onLevels={toLevels} started={Object.keys(best).length > 0} />
      )}
      {playing && (
        <PlayHud level={L} index={levelIdx} strokes={strokes} best={best[levelIdx]} muted={muted} onMute={toggleMute}
          onBack={toLevels} onRetry={() => play(levelIdx)} />
      )}
      {screen === "levels" && (
        <LevelSelect best={best} total={total} onPick={play} onBack={toTitle} />
      )}
      {playing && result && (
        <ResultCard result={result} level={L} index={levelIdx} last={levelIdx === LEVELS.length - 1}
          onRetry={() => play(levelIdx)} onNext={() => (levelIdx < LEVELS.length - 1 ? play(levelIdx + 1) : toLevels())} onLevels={toLevels} />
      )}
    </ZStack>
  );
}

/** The page itself. Memoized: its worklets are sent to the main thread once, not on every HUD change. */
const GameCanvas = memo(function GameCanvas({ game, ctl, pad, onOut }: {
  game: SharedValue<Game>; ctl: SharedValue<Control>; pad: SharedValue<Gamepad>; onOut: (type: number, a: number, b: number, c: number) => void;
}) {
  return (
    <Canvas
      frame={{ maxWidth: "infinity", maxHeight: "infinity" }}
      effect={{ type: "paper", amount: 0.45, tint: "#f3e6c4" }}
      dragMinimumDistance={2}
      onDrag={(e) => {
        "worklet";
        const g = game.value;
        g.dragOn = true;
        g.dragX = e.translation.x / g.vs;
        g.dragY = e.translation.y / g.vs;
      }}
      onDragEnd={() => {
        "worklet";
        const g = game.value;
        g.dragOn = false;
        g.shoot = true;
      }}
      update={(dt) => {
        const g = game.value;
        tick(g, ctl.value, pad.value, dt);
        if (g.out.length) {
          for (let i = 0; i < g.out.length; i += 4) runOnJS(onOut)(g.out[i], g.out[i + 1], g.out[i + 2], g.out[i + 3]);
          g.out.length = 0;
        }
      }}
      draw={(ctx, size, t) => {
        const g = game.value;
        drawPaper(ctx, size.width, size.height);
        const Lv = g.L;
        if (!Lv || ctl.value.top < 0) return;
        const availH = size.height - g.top - g.bottom;
        const s = Math.min((size.width - 12) / W, availH / H);
        const ox = (size.width - W * s) / 2;
        const oy = g.top + (availH - H * s) / 2;
        g.vs = s; g.vx0 = ox; g.vy0 = oy;
        const shx = g.shake > 0 ? (Math.random() - 0.5) * g.shake * 2 : 0;
        const shy = g.shake > 0 ? (Math.random() - 0.5) * g.shake * 2 : 0;
        ctx.save();
        ctx.translate(ox + shx, oy + shy);
        ctx.scale(s, s);
        ctx.sketchSeed = 1 + (Math.floor(t * 4) % 3);
        drawDoodles(ctx, Lv, t);
        drawCourse(ctx, Lv, g.splats);
        drawProps(ctx, Lv, g.time, g.bumpT, g.mode === MODE_SINK ? Math.min(1, g.modeT / 0.4) : g.mode === MODE_DONE ? 1 : 0);
        drawTrail(ctx, g.trail);
        if (g.aimOn && g.mode === MODE_IDLE) drawAim(ctx, g.bx, g.by, g.aimA, g.aimP, t);
        if (g.mode !== MODE_SPLASH && g.mode !== MODE_DONE) drawBall(ctx, g.bx, g.by, g.scale, g.sq, g.sqA, g.lookX, g.lookY, g.blink > 0);
        drawParticles(ctx, g.parts);
        ctx.restore();
        // A new hole is revealed top to bottom, like a page scrolling in.
        if (g.page > 0) {
          const e = g.page * g.page * (3 - 2 * g.page);
          drawPaper(ctx, size.width, size.height, oy - 10 + (1 - e) * (H * s + 30));
        }
      }}
    />
  );
});

// MARK: Bits of UI that look drawn

function SketchButton({ title, icon, color = "#fffdf6", text = INK, size = 22, onPress, tilt = -1.5, wide }: {
  title: string; icon?: string; color?: ColorValue; text?: ColorValue; size?: number; onPress: () => void; tilt?: number; wide?: boolean;
}) {
  return (
    <Button onPress={onPress} pressedScale={0.92} accessibilityLabel={title}>
      <HStack spacing={8} padding={{ horizontal: wide ? 34 : 18, vertical: size > 24 ? 12 : 8 }} rotation={tilt}>
        {/* The wobbly outline is its own layer, so the words stay crisp. */}
        <Background>
          <RoundedRectangle cornerRadius={14} fill={color} stroke={INK} lineWidth={2.5}
            shadow={{ radius: 0, x: 3, y: 4, color: "#26324a" }} effect={{ type: "sketch", amount: 1.6, fps: 4 }} />
        </Background>
        {icon && <Image systemName={icon} font={{ size: size * 0.8, weight: "bold" }} foregroundStyle={text} />}
        <Text font={{ name: HAND, size }} foregroundStyle={text}>{title}</Text>
      </HStack>
    </Button>
  );
}

function TextLink({ title, icon, onPress }: { title: string; icon: string; onPress: () => void }) {
  return (
    <Button onPress={onPress} pressedScale={0.9} accessibilityLabel={title}>
      <HStack spacing={5} padding={{ vertical: 4, horizontal: 6 }}>
        <Image systemName={icon} font={{ size: 14, weight: "bold" }} foregroundStyle="#26324acc" />
        <Text font={{ name: HAND, size: 18 }} foregroundStyle="#26324acc" underline>{title}</Text>
      </HStack>
    </Button>
  );
}

function IconButton({ icon, onPress, label }: { icon: string; onPress: () => void; label: string }) {
  return (
    <Button onPress={onPress} pressedScale={0.85} accessibilityLabel={label}>
      <Image systemName={icon} font={{ size: 17, weight: "bold" }} foregroundStyle={INK} frame={{ width: 42, height: 42 }}
        background="#fffdf6" cornerRadius={21} border={{ color: INK, width: 2 }} effect={{ type: "sketch", amount: 1.2, fps: 4 }} />
    </Button>
  );
}

function StarRow({ n, size = 18, pop = false }: { n: number; size?: number; pop?: boolean }) {
  return (
    <HStack spacing={size * 0.2}>
      {[0, 1, 2].map((i) => (
        <Image key={i} systemName={i < n ? "star.fill" : "star"} font={{ size, weight: "bold" }} foregroundStyle={i < n ? YELLOW : "#26324a55"}
          rotation={(i - 1) * 8} shadow={i < n ? { radius: 0, x: 1, y: 1.5, color: INK } : undefined}
          initial={pop ? { scale: 0, rotation: -90 } : undefined}
          initialAnimation={pop ? { type: "spring", bounce: 0.55, duration: 0.45, delay: 0.15 + i * 0.18 } : undefined} />
      ))}
    </HStack>
  );
}

function PaperCard({ children, tilt = -1.2 }: { children: ReactNode; tilt?: number }) {
  return (
    <ZStack alignment="top">
      <VStack spacing={12} padding={{ horizontal: 26, top: 28, bottom: 22 }} frame={{ width: 320 }} rotation={tilt}>
        <Background>
          <RoundedRectangle cornerRadius={6} fill="#fffdf6" stroke={INK} lineWidth={2.5}
            shadow={{ radius: 0, x: 4, y: 5, color: "#26324a" }} effect={{ type: "sketch", amount: 1.4, fps: 4 }} />
        </Background>
        {children}
      </VStack>
      {/* Tape. */}
      <HStack frame={{ width: 330 }}>
        <Spacer />
        <VStack frame={{ width: 74, height: 22 }} background="#f6e7a0cc" rotation={-6} offset={{ y: -10 }} />
        <Spacer minLength={120} />
        <VStack frame={{ width: 60, height: 22 }} background="#f6e7a0cc" rotation={5} offset={{ y: -9 }} />
        <Spacer />
      </HStack>
    </ZStack>
  );
}

// MARK: Screens

function TitleScreen({ total, max, muted, onMute, onPlay, onLevels, started }: {
  total: number; max: number; muted: boolean; onMute: () => void; onPlay: () => void; onLevels: () => void; started: boolean;
}) {
  return (
    <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }} padding={{ horizontal: 20, top: 6, bottom: 10 }}>
      <HStack>
        <Spacer />
        <IconButton icon={muted ? "speaker.slash.fill" : "speaker.wave.2.fill"} onPress={onMute} label={muted ? "Sound on" : "Mute"} />
      </HStack>
      <VStack spacing={-14} offset={{ y: -26 }}>
        <Text font={{ name: MARKER, size: 66 }} foregroundStyle={INK} rotation={-6} shadow={{ radius: 0, x: 3, y: 3, color: YELLOW }}
          initial={{ scale: 0.6, opacity: 0, rotation: -20 }} initialAnimation={{ type: "spring", bounce: 0.5, duration: 0.6 }}>Scribble</Text>
        <Text font={{ name: MARKER, size: 74 }} foregroundStyle={RED} rotation={-3} offset={{ x: 52 }} shadow={{ radius: 0, x: 3, y: 3, color: INK }}
          textEffect={{ type: "wave", amount: 0.5, speed: 0.6 }}
          initial={{ scale: 0.6, opacity: 0, rotation: 15 }} initialAnimation={{ type: "spring", bounce: 0.5, duration: 0.6, delay: 0.15 }}>Putt</Text>
        <Text font={{ name: HAND, size: 17 }} foregroundStyle="#26324acc" rotation={-2} padding={{ top: 20 }}>mini-golf in the margins</Text>
      </VStack>
      <Spacer />
      <VStack spacing={14}>
        <SketchButton title={started ? "Keep putting" : "Play"} icon="play.fill" color={GRASS} text="#fffdf6" size={28} wide onPress={onPlay} tilt={-2} />
        <HStack spacing={14}>
          <SketchButton title="Holes" icon="square.grid.3x3.fill" onPress={onLevels} tilt={1.5} />
          <HStack spacing={4} padding={{ horizontal: 12, vertical: 8 }} rotation={2}>
            <Image systemName="star.fill" foregroundStyle={YELLOW} font={{ size: 20, weight: "bold" }} shadow={{ radius: 0, x: 1, y: 1.5, color: INK }} />
            <Text font={{ name: HAND, size: 20 }} foregroundStyle={INK}>{`${total} / ${max}`}</Text>
          </HStack>
        </HStack>
      </VStack>
    </VStack>
  );
}

function PlayHud({ level, index, strokes, best, muted, onMute, onBack, onRetry }: {
  level: Level; index: number; strokes: number; best?: number; muted: boolean; onMute: () => void; onBack: () => void; onRetry: () => void;
}) {
  const ink = level.par + 2;
  return (
    <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }} padding={{ horizontal: 16, top: 6, bottom: 8 }}>
      <HStack alignment="top">
        <IconButton icon="chevron.left" onPress={onBack} label="Holes" />
        <Spacer />
        <VStack spacing={-4}>
          <Text font={{ name: "MarkerFelt-Thin", size: 14 }} foregroundStyle="#26324a99">{`Hole ${index + 1} · par ${level.par}`}</Text>
          <Text font={{ name: MARKER, size: 26 }} foregroundStyle={INK} rotation={-1.5} key={level.name}
            initial={{ opacity: 0, scale: 0.8 }} initialAnimation="bouncy">{level.name}</Text>
        </VStack>
        <Spacer />
        <IconButton icon={muted ? "speaker.slash.fill" : "speaker.wave.2.fill"} onPress={onMute} label={muted ? "Sound on" : "Mute"} />
      </HStack>
      <HStack spacing={8} padding={{ top: 4, leading: 18 }}>
        <Text font={{ name: HAND, size: 15 }} foregroundStyle="#26324aaa">ink</Text>
        <HStack spacing={1}>
          {Array.from({ length: ink }, (_, i) => (
            <Image key={i} systemName={i < strokes ? "pencil.slash" : "pencil"} font={{ size: 19, weight: "semibold" }}
              foregroundStyle={i < strokes ? "#26324a40" : i < level.par ? INK : ORANGE}
              scale={i === strokes - 1 ? 0.85 : 1} animation="bouncy" />
          ))}
        </HStack>
        <Spacer />
        <Text font={{ name: "MarkerFelt-Thin", size: 15 }} foregroundStyle="#26324aaa">{best ? `best ${best}` : "no best yet"}</Text>
        <Button onPress={onRetry} accessibilityLabel="Restart hole">
          <Image systemName="arrow.counterclockwise" font={{ size: 15, weight: "bold" }} foregroundStyle={INK} padding={6} />
        </Button>
      </HStack>
      <Spacer />
      <Text font={{ name: HAND, size: 16 }} foregroundStyle="#26324acc" rotation={-1.5} key={level.tip}
        initial={{ opacity: 0, y: 10 }} initialAnimation={{ type: "easeOut", duration: 0.6, delay: 0.3 }}>{`✎ ${level.tip}`}</Text>
    </VStack>
  );
}

function LevelSelect({ best, total, onPick, onBack }: { best: Record<string, number>; total: number; onPick: (i: number) => void; onBack: () => void }) {
  const rows: number[][] = [];
  for (let i = 0; i < LEVELS.length; i += 3) rows.push([i, i + 1, i + 2].filter((k) => k < LEVELS.length));
  return (
    <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }} padding={{ horizontal: 16, top: 6 }} spacing={10}
>
      <HStack>
        <IconButton icon="chevron.left" onPress={onBack} label="Back" />
        <Spacer />
        <Text font={{ name: MARKER, size: 32 }} foregroundStyle={INK} rotation={-2}>Pick a hole</Text>
        <Spacer />
        <HStack spacing={3}>
          <Image systemName="star.fill" foregroundStyle={YELLOW} font={{ size: 16, weight: "bold" }} shadow={{ radius: 0, x: 1, y: 1, color: INK }} />
          <Text font={{ name: HAND, size: 16 }} foregroundStyle={INK}>{String(total)}</Text>
        </HStack>
      </HStack>
      <VStack spacing={16} padding={{ top: 12 }}>
        {rows.map((row, r) => (
          <HStack key={r} spacing={14}>
            {row.map((i) => {
              const open = i === 0 || !!best[i - 1] || !!best[i];
              const n = stars(best[i], LEVELS[i].par);
              return (
                <Button key={i} onPress={() => open && onPick(i)} pressedScale={0.9} accessibilityLabel={`Hole ${i + 1}`}>
                  <VStack spacing={2} frame={{ width: 104, height: 104 }}
                    rotation={((i * 37) % 7) - 3} opacity={open ? 1 : 0.5}
                    initial={{ scale: 0.6, opacity: 0 }} initialAnimation={{ type: "spring", bounce: 0.45, duration: 0.4, delay: i * 0.03 }}>
                    <Background>
                      <RoundedRectangle cornerRadius={4} fill={open ? NOTE_COLORS[i % NOTE_COLORS.length] : "#f3eddc"} stroke={INK} lineWidth={2}
                        shadow={{ radius: 0, x: 3, y: 3, color: "#26324a" }} effect={{ type: "sketch", amount: 1.3, fps: 3 }} />
                    </Background>
                    {open ? (
                      <>
                        <Text font={{ name: MARKER, size: 34 }} foregroundStyle={INK}>{String(i + 1)}</Text>
                        <Text font={{ name: HAND, size: 11 }} foregroundStyle="#26324acc" lineLimit={1} minimumScaleFactor={0.7}>{LEVELS[i].name}</Text>
                        <StarRow n={n} size={15} />
                      </>
                    ) : (
                      <Image systemName="lock.fill" font={{ size: 26 }} foregroundStyle="#26324a77" />
                    )}
                  </VStack>
                </Button>
              );
            })}
          </HStack>
        ))}
      </VStack>
      <Spacer />
    </VStack>
  );
}

function ResultCard({ result, level, index, last, onRetry, onNext, onLevels }: {
  result: NonNullable<Result>; level: Level; index: number; last: boolean; onRetry: () => void; onNext: () => void; onLevels: () => void;
}) {
  if (result.kind === "out") {
    return (
      <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }} background="#26324a33">
        <Spacer />
        <ZStack initial={{ y: 300, rotation: 10 }} initialAnimation={{ type: "spring", bounce: 0.3, duration: 0.5 }}>
          <PaperCard tilt={1.5}>
            <Text font={{ name: MARKER, size: 40 }} foregroundStyle={RED} rotation={-3}>Out of ink!</Text>
            <Text font={{ name: HAND, size: 17 }} foregroundStyle={INK} textAlignment="center">
              {`Hole ${index + 1} gives you ${level.par + 2} strokes. Try another line?`}
            </Text>
            <SketchButton title="Try again" icon="arrow.counterclockwise" color={ORANGE} text="#fffdf6" size={24} wide onPress={onRetry} />
            <TextLink title="holes" icon="square.grid.3x3" onPress={onLevels} />
          </PaperCard>
        </ZStack>
        <Spacer minLength={60} />
      </VStack>
    );
  }
  const n = stars(result.strokes, level.par);
  const diff = result.strokes - level.par;
  const title = result.strokes === 1 ? "Hole in one!" : diff <= -2 ? "Eagle!" : diff === -1 ? "Birdie!" : diff === 0 ? "Par. Neat!" : diff === 1 ? "Bogey" : "Phew!";
  return (
    <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>
      <Spacer />
      <ZStack initial={{ y: 320, rotation: -12 }} initialAnimation={{ type: "spring", bounce: 0.35, duration: 0.55 }}>
        <PaperCard>
          <Text font={{ name: MARKER, size: result.strokes === 1 ? 44 : 40 }} foregroundStyle={n === 3 ? GRASS : INK} rotation={-3}
            textEffect={result.strokes === 1 ? { type: "wave", amount: 0.8 } : undefined}>{title}</Text>
          <StarRow n={n} size={38} pop />
          <Text font={{ name: "MarkerFelt-Thin", size: 19 }} foregroundStyle={INK}>
            {`${result.strokes} stroke${result.strokes === 1 ? "" : "s"} · par ${level.par}`}
          </Text>
          {result.best && <Text font={{ name: HAND, size: 15 }} foregroundStyle={RED} rotation={-4}>new best!</Text>}
          {last && <Text font={{ name: HAND, size: 15 }} foregroundStyle={PURPLE}>That's the whole notebook!</Text>}
          <SketchButton title={last ? "All holes" : "Next hole"} icon={last ? "square.grid.3x3.fill" : "arrow.right"} color={GRASS} text="#fffdf6" size={24} wide onPress={onNext} />
          <HStack spacing={28}>
            <TextLink title="again" icon="arrow.counterclockwise" onPress={onRetry} />
            <TextLink title="holes" icon="square.grid.3x3" onPress={onLevels} />
          </HStack>
        </PaperCard>
      </ZStack>
      <Spacer minLength={50} />
    </VStack>
  );
}

void PINK;
