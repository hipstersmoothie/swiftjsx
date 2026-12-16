// Duskroll: a glossy marble rolls down a floating track into the sunset.
// Swipe (or the pad, or the arrow keys) to switch lanes, swipe up or tap to
// hop the hurdles, steer around the pillars, scoop up gems. It speeds up as
// you go. Before the first run the marble rolls by itself (attract mode).
import { memo, useEffect, useState, useSyncExternalStore, type ReactNode } from "react";
import {
  VStack, HStack, ZStack, Text, Button, Spacer, Image, Rectangle,
  Scene3D, Box, Sphere, Cylinder, Cone, Group, Light, Particles, Plane,
  VirtualPad, useGamepad, useSharedValue, useFrameCallback, useAnimatedStyle,
  useSong, playSound, haptic, usePersistentState, type SharedValue, type ColorValue,
} from "swiftjsx";
import {
  fresh, step, steer, jump, slam, score as scoreOf, type Game, type Hooks,
  LANE_W, R, P, SEGS, AHEAD, NH, NP, NG, HURDLE_H, HURDLE_D, PILLAR_H, PILLAR_W, PILLAR_D,
} from "./game";
import { RUN_SONG, TITLE_SONG, OVER_SONG } from "./songs";

type Phase = "title" | "play" | "over";
type Tick = SharedValue<number>;
type G = SharedValue<Game>;

// MARK: Little stores, so a gem re-renders the HUD and not the scene.

function store<T>(initial: T) {
  let value = initial;
  const subs = new Set<() => void>();
  return {
    get: () => value,
    set(next: T) { value = next; subs.forEach((f) => f()); },
    subscribe(f: () => void) { subs.add(f); return () => { subs.delete(f); }; },
  };
}
function useStore<T>(s: ReturnType<typeof store<T>>): T {
  return useSyncExternalStore(s.subscribe, s.get);
}
const hud = store({ score: 0, gems: 0 });
const fx = store({ gem: 0, smash: 0, crash: 0, shield: 0 });
const mile = store({ n: 0, m: 0 });
const hits = store({ n: 0, crash: false });
const ui = { over: (_score: number, _gems: number, _dist: number) => {} };

const hooks: Hooks = {
  onHud: (score, gems) => hud.set({ score, gems }),
  onGem: () => fx.set({ ...fx.get(), gem: fx.get().gem + 1 }),
  onSmash: () => { fx.set({ ...fx.get(), smash: fx.get().smash + 1 }); hits.set({ n: hits.get().n + 1, crash: false }); },
  onShield: () => fx.set({ ...fx.get(), shield: fx.get().shield + 1 }),
  onCrash: () => { fx.set({ ...fx.get(), crash: fx.get().crash + 1 }); hits.set({ n: hits.get().n + 1, crash: true }); },
  onOver: (score, gems, dist) => ui.over(score, gems, dist),
  onMile: (m) => mile.set({ n: mile.get().n + 1, m }),
};

// MARK: Palette

const C = {
  skyTop: "#2d1b5e", skyMid: "#8a4f9e", skyLow: "#ff8fa3", horizon: "#ffc98b",
  sea: "#6a4c9c", track: "#fff1e6", stripe: "#ffe0d2", dash: "#ffffff", curb: "#ff7aa2",
  marble: "#ff5d73", band: "#fff7ef", hurdle: "#2ec4b6", pillar: "#7b6cf6", gem: "#ffc94d",
  shield: "#7df9ff", sun: "#ffd27a", far: "#b78bd6", near: "#8c63b8", island: "#ffd3b0", tree: "#3fb8a6",
} as const;

// MARK: The app

export default function App() {
  const [phase, setPhase] = useState<Phase>("title");
  const [best, setBest] = usePersistentState("best", 0);
  const [muted, setMuted] = usePersistentState("muted", false);
  const [result, setResult] = useState({ score: 0, gems: 0, dist: 0, newBest: false });
  const G = useSharedValue<Game>(fresh(true));
  const T = useSharedValue(0);
  const Q = useSharedValue(muted);
  const [paused, setPaused] = useState(false);
  const PZ = useSharedValue(false);
  const pause = (on: boolean) => { setPaused(on); PZ.value = on; if (!muted) playSound("select", { volume: 0.3, pitch: on ? 0.8 : 1.1 }); };
  const pad = useGamepad({
    onPress: (b) => {
      if (phase === "play" && b === "start") pause(!paused);
      else if (phase === "play" && paused && b === "a") pause(false);
      else if (phase !== "play" && (b === "start" || b === "a")) start();
    },
  });

  useEffect(() => { Q.value = muted; }, [muted]);
  useSong(phase === "play" ? RUN_SONG : phase === "over" ? OVER_SONG : TITLE_SONG, { volume: paused && phase === "play" ? 0.25 : 0.7, playing: !muted });

  ui.over = (score, gems, dist) => {
    const newBest = !demo && score > best;
    if (newBest) setBest(score);
    setResult({ score, gems, dist, newBest });
    setPhase("over");
    if (!muted) playSound(newBest ? "win" : "lose", { volume: 0.5 });
  };

  useFrameCallback((f) => {
    if (PZ.value) return;
    const g = G.value;
    const p = pad.value;
    g.quiet = g.auto || Q.value;
    if (g.mode === 1) {
      const left = p.x < -0.5, right = p.x > 0.5, up = p.y < -0.5 || p.a, down = p.y > 0.5 || p.b;
      if (left && !g.pl) steer(g, -1);
      if (right && !g.pr) steer(g, 1);
      if (up && !g.pj) jump(g);
      if (down && !g.ps) slam(g);
      g.pl = left; g.pr = right; g.pj = up; g.ps = down;
      // Holding a finger still (or A / up) keeps the marble hopping.
      if (g.dragging && !g.moved) g.touchT += f.dt;
      const touchHold = g.dragging && !g.moved && g.touchT > 0.18;
      if (touchHold && g.touchT - f.dt <= 0.18) jump(g);
      g.hold = up || touchHold;
    }
    step(g, f.dt, hooks);
    T.value = f.timestamp;
  });

  const [demo, setDemo] = useState(false);
  function start(asDemo = false) {
    setDemo(asDemo);
    G.value = fresh(false, asDemo);
    setPaused(false);
    PZ.value = false;
    hud.set({ score: 0, gems: 0 });
    setPhase("play");
    haptic("medium");
    if (!muted) playSound("select", { volume: 0.4 });
  }

  return (
    <ZStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }} ignoresSafeArea
      background={{ gradient: [C.skyTop, C.skyMid, C.skyLow, C.horizon] }}
      interactiveDismissDisabled={phase === "play"} preferredColorScheme="dark">
      <World G={G} T={T} phase={phase} />

      {/* Swipes anywhere: sideways switches lanes, up hops, down slams; a tap hops too. */}
      {phase === "play" && (
        <Rectangle fill="white" opacity={0.001} frame={{ maxWidth: "infinity", maxHeight: "infinity" }}
          dragMinimumDistance={0}
          onDrag={(e) => {
            "worklet";
            const g = G.value;
            if (g.mode !== 1) return;
            if (!g.dragging) { g.dragging = true; g.sx = 0; g.sy = 0; g.swUsedY = false; g.moved = false; g.touchT = 0; }
            const dx = e.translation.x - g.sx, dy = e.translation.y - g.sy;
            if (Math.abs(dx) > 24 && Math.abs(dx) > Math.abs(dy)) {
              steer(g, dx > 0 ? 1 : -1);
              g.sx = e.translation.x; g.sy = e.translation.y; g.moved = true;
            } else if (!g.swUsedY && Math.abs(dy) > 24 && Math.abs(dy) > Math.abs(dx)) {
              if (dy < 0) jump(g); else slam(g);
              g.swUsedY = true; g.sx = e.translation.x; g.sy = e.translation.y; g.moved = true;
            }
          }}
          onDragEnd={(e) => {
            "worklet";
            const g = G.value;
            g.dragging = false;
            g.hold = false;
            if (g.mode === 1 && !g.moved && g.touchT <= 0.18 && Math.abs(e.translation.x) < 14 && Math.abs(e.translation.y) < 14) jump(g);
          }} />
      )}

      <Flash />

      {phase === "play" && (
        <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "top" }} padding={{ top: 14, horizontal: 18 }}>
          <Hud muted={muted} onMute={() => setMuted(!muted)} onPause={() => pause(true)} />
          {demo && (
            <Text font={{ size: 12, weight: "heavy", design: "rounded" }} kerning={2} foregroundStyle="white" padding={{ horizontal: 10, vertical: 4 }}
              background="black/25" cornerRadius="capsule">DEMO RUN</Text>
          )}
          <Milestone />
        </VStack>
      )}

      {phase === "play" && (
        <VirtualPad layout="dpad" buttons={["a"]} labels={{ a: "HOP" }} look="glass" size={112} opacity={0.55}
          accent={C.curb} padding={{ bottom: 18, horizontal: 10 }} />
      )}

      {phase === "play" && paused && (
        <VStack spacing={16} frame={{ maxWidth: "infinity", maxHeight: "infinity" }} background="#2d1b5e/45">
          <Text font={{ size: 40, weight: "black", design: "rounded" }} foregroundStyle="white" shadow={{ radius: 10, color: "#2d1b5e/60" }}>Paused</Text>
          <PlayButton title="Resume" onPress={() => pause(false)} />
        </VStack>
      )}
      {phase === "title" && <Title best={best} muted={muted} onMute={() => setMuted(!muted)} onPlay={() => start()} onDemo={() => start(true)} />}
      {phase === "over" && <Over {...result} best={best} onPlay={() => start()} />}
    </ZStack>
  );
}

// MARK: Overlays

function Title({ best, muted, onMute, onPlay, onDemo }: { best: number; muted: boolean; onMute: () => void; onPlay: () => void; onDemo: () => void }) {
  return (
    <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }} padding={{ top: 54, bottom: 34, horizontal: 24 }}>
      <HStack>
        <Spacer />
        <MuteButton muted={muted} onPress={onMute} />
      </HStack>
      <VStack spacing={2} initial={{ opacity: 0, y: -24 }} initialAnimation="bouncy">
        <Text font={{ size: 60, weight: "black", design: "rounded" }} kerning={1}
          foregroundStyle={{ gradient: ["#fff6d6", "#ffd1a8", "#ff8fb1"] }}
          shadow={{ radius: 14, y: 5, color: "#3b1450/55" }} textEffect={{ type: "wave", amount: 0.5, speed: 0.6 }} onLongPress={onDemo}>DUSKROLL</Text>
        <Text font={{ size: 17, weight: "semibold", design: "rounded" }} foregroundStyle="white/90"
          shadow={{ radius: 6, color: "#3b1450/50" }}>roll into the sunset</Text>
      </VStack>
      <Spacer />
      <VStack spacing={14} initial={{ opacity: 0, y: 30 }} initialAnimation="bouncy">
        <PlayButton title="Play" onPress={onPlay} />
        {best > 0 && (
          <HStack spacing={6} padding={{ horizontal: 14, vertical: 6 }} background="black/25" cornerRadius="capsule">
            <Image systemName="crown.fill" foregroundStyle={C.gem} font="caption" />
            <Text font={{ size: 15, weight: "bold", design: "rounded" }} foregroundStyle="white" monospacedDigit>{`Best ${best}`}</Text>
          </HStack>
        )}
        <Text font={{ size: 13, weight: "medium", design: "rounded" }} foregroundStyle="white/85" textAlignment="center"
          shadow={{ radius: 4, color: "#3b1450/60" }}>
          Swipe to switch lanes · tap to hop, hold to keep hopping{"\n"}Grab the gold gems · hop teal hurdles · dodge pillars
        </Text>
      </VStack>
    </VStack>
  );
}

function Over({ score, gems, dist, newBest, best, onPlay }: { score: number; gems: number; dist: number; newBest: boolean; best: number; onPlay: () => void }) {
  return (
    <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }} padding={{ horizontal: 24 }}>
      <VStack spacing={12} padding={{ horizontal: 26, vertical: 24 }} frame={{ width: 310 }} background="ultraThinMaterial" cornerRadius={30}
        shadow={{ radius: 30, y: 12, color: "#2d1b5e/50" }} colorScheme="dark" initial={{ opacity: 0, scale: 0.85, y: 30 }} initialAnimation="bouncy">
        <Text font={{ size: 15, weight: "heavy", design: "rounded" }} foregroundStyle="white/70" kerning={2}>RUN OVER</Text>
        <Text font={{ size: 64, weight: "black", design: "rounded" }} foregroundStyle={{ gradient: ["#fff6d6", "#ffb4a2"] }} monospacedDigit
          initial={{ scale: 0.4 }} initialAnimation={{ type: "spring", duration: 0.5, bounce: 0.5 } as any}>{String(score)}</Text>
        <HStack spacing={18}>
          <Stat icon="arrow.up.forward" color="#ffd1a8" value={`${dist} m`} />
          <Stat icon="diamond.fill" color={C.gem} value={String(gems)} />
        </HStack>
        {newBest ? (
          <Text font={{ size: 20, weight: "heavy", design: "rounded" }} textEffect={{ type: "rainbow" }}>New best!</Text>
        ) : (
          <Text font={{ size: 15, weight: "semibold", design: "rounded" }} foregroundStyle="white/65">{`Best ${best}`}</Text>
        )}
        <PlayButton title="Roll again" onPress={onPlay} />
      </VStack>
    </VStack>
  );
}

function Stat({ icon, color, value }: { icon: string; color: ColorValue; value: string }) {
  return (
    <HStack spacing={6}>
      <Image systemName={icon} foregroundStyle={color} font="subheadline" />
      <Text font={{ size: 17, weight: "bold", design: "rounded" }} foregroundStyle="white" monospacedDigit>{value}</Text>
    </HStack>
  );
}

function PlayButton({ title, onPress }: { title: string; onPress: () => void }) {
  return (
    <Button onPress={onPress} pressedScale={0.94}>
      <HStack spacing={10} padding={{ horizontal: 38, vertical: 15 }} background={{ gradient: ["#ff9a8b", "#ff6a88", "#c86dd7"], start: "leading", end: "trailing" }}
        cornerRadius="capsule" shadow={{ radius: 14, y: 6, color: "#ff6a88/50" }}>
        <Image systemName="play.fill" foregroundStyle="white" />
        <Text font={{ size: 20, weight: "heavy", design: "rounded" }} foregroundStyle="white">{title}</Text>
      </HStack>
    </Button>
  );
}

function MuteButton({ muted, onPress }: { muted: boolean; onPress: () => void }) {
  return (
    <Button onPress={onPress} pressedScale={0.9}>
      <Image systemName={muted ? "speaker.slash.fill" : "speaker.wave.2.fill"} foregroundStyle="white" font="callout"
        frame={{ width: 38, height: 38 }} background="black/25" cornerRadius="capsule" />
    </Button>
  );
}

function Hud({ muted, onMute, onPause }: { muted: boolean; onMute: () => void; onPause: () => void }) {
  const h = useStore(hud);
  const f = useStore(fx);
  return (
    <HStack alignment="top">
      <VStack alignment="leading" spacing={-4}>
        <Text font={{ size: 12, weight: "heavy", design: "rounded" }} foregroundStyle="white/75" kerning={1.5}>SCORE</Text>
        <Text font={{ size: 38, weight: "black", design: "rounded" }} foregroundStyle="white" monospacedDigit
          shadow={{ radius: 8, y: 2, color: "#3b1450/55" }}>{String(h.score)}</Text>
      </VStack>
      <Spacer />
      <HStack spacing={10}>
        {f.shield > f.smash && (
          <Image systemName="shield.fill" foregroundStyle={C.shield} font="headline" frame={{ width: 38, height: 38 }} background="black/22"
            cornerRadius="capsule" initial={{ scale: 0 }} initialAnimation="bouncy" />
        )}
        <HStack spacing={6} padding={{ horizontal: 12, vertical: 7 }} background="black/22" cornerRadius="capsule"
          keyframes={{ trigger: h.gems, steps: [{ scale: 1.22, duration: 0.07 }, { scale: 1, duration: 0.18 }] }}>
          <Image systemName="diamond.fill" foregroundStyle={C.gem} font="subheadline" />
          <Text font={{ size: 18, weight: "heavy", design: "rounded" }} foregroundStyle="white" monospacedDigit>{String(h.gems)}</Text>
        </HStack>
        <MuteButton muted={muted} onPress={onMute} />
        <Button onPress={onPause} pressedScale={0.9}>
          <Image systemName="pause.fill" foregroundStyle="white" font="callout" frame={{ width: 38, height: 38 }} background="black/25" cornerRadius="capsule" />
        </Button>
      </HStack>
    </HStack>
  );
}

function Milestone() {
  const m = useStore(mile);
  const [shown, setShown] = useState(0);
  useEffect(() => {
    if (!m.n) return;
    setShown(m.n);
    const timer = setTimeout(() => setShown(0), 1500);
    return () => clearTimeout(timer);
  }, [m.n]);
  if (!shown) return null;
  return (
    <Text key={shown} font={{ size: 30, weight: "black", design: "rounded" }} foregroundStyle={{ gradient: ["#fff6d6", "#ffd27a"] }}
      shadow={{ radius: 10, y: 3, color: "#3b1450/60" }} padding={{ top: 40 }}
      initial={{ opacity: 0, scale: 0.4, y: 20 }} initialAnimation={{ type: "spring", duration: 0.45, bounce: 0.5 } as any}>{`${m.m} m!`}</Text>
  );
}

function Flash() {
  const h = useStore(hits);
  return (
    <Rectangle fill={h.crash ? "white" : C.shield} opacity={0} allowsHitTesting={false} ignoresSafeArea
      frame={{ maxWidth: "infinity", maxHeight: "infinity" }}
      keyframes={{ trigger: h.n, steps: [{ opacity: h.crash ? 0.85 : 0.5, duration: 0.03 }, { opacity: 0, duration: 0.45, animation: "easeOut" }] }} />
  );
}

// MARK: The 3D world

const CAMERAS = {
  play: { follow: "cam", offset: [0, 2.5, 4.9] as const, lookAhead: [0, 0.1, -6] as const, lag: 0.09, fov: 62 },
  over: { follow: "cam", offset: [1.8, 1.6, 3.6] as const, lookAhead: [0, -1.3, 0.4] as const, lag: 0.6, fov: 60 },
  title: [
    { follow: "cam", offset: [2.3, 1.5, 3.8] as const, lookAhead: [0, -0.1, -0.8] as const, lag: 0.9, fov: 58 },
    { follow: "cam", offset: [0, 4.2, 7.2] as const, lookAhead: [0, -0.6, -4] as const, lag: 0.9, fov: 58 },
    { follow: "cam", offset: [-2.4, 1.1, 3.0] as const, lookAhead: [0, 0, -0.6] as const, lag: 0.9, fov: 58 },
    { follow: "cam", offset: [4.6, 3.2, 5.5] as const, lookAhead: [0, -0.4, -3] as const, lag: 0.9, fov: 58 },
  ],
};

const World = memo(function World({ G, T, phase }: { G: G; T: Tick; phase: Phase }) {
  const [shot, setShot] = useState(0);
  const h = useStore(hits);
  useEffect(() => {
    if (phase !== "title") return;
    const timer = setInterval(() => setShot((s) => (s + 1) % CAMERAS.title.length), 4200);
    return () => clearInterval(timer);
  }, [phase]);
  const camera = phase === "play" ? CAMERAS.play : phase === "over" ? CAMERAS.over : CAMERAS.title[shot];
  const cam = useAnimatedStyle(() => {
    if (T.value < 0) return {};
    const g = G.value;
    return { position: [g.x * (g.auto ? 0.9 : 0.55), R + g.y * 0.45, g.z] } as any;
  });
  return (
    <Scene3D frame={{ maxWidth: "infinity", maxHeight: "infinity" }} ignoresSafeArea controls="none" environment="sunset"
      camera={camera as any} shake={{ trigger: h.n, amount: h.crash ? 0.2 : 0.09, duration: h.crash ? 0.5 : 0.3 }}>
      <Light type="directional" rotation={[-62, 24, 0]} intensity={2600} color="#ffe6cc" castsShadow />
      <Group name="cam" animatedStyle={cam} />
      <Backdrop />
      <Track G={G} T={T} />
      <Scenery G={G} T={T} side={-1} period={54} />
      <Scenery G={G} T={T} side={1} period={66} />
      {Array.from({ length: NH }, (_, i) => <Hurdle key={`h${i}`} G={G} T={T} i={i} />)}
      {Array.from({ length: NP }, (_, i) => <Pillar key={`p${i}`} G={G} T={T} i={i} />)}
      {Array.from({ length: NG }, (_, i) => <Gem key={`g${i}`} G={G} T={T} i={i} />)}
      <ShieldPickup G={G} T={T} />
      <Marble G={G} T={T} />
    </Scene3D>
  );
});

/** The far scenery: a sea, a low sun, layered mountains and clouds (static: it's far enough not to move). */
const Backdrop = memo(function Backdrop() {
  return (
    <>
      <Plane size={[900, 760]} position={[0, -7, -300]} material={{ color: C.sea, roughness: 0.9, emissive: C.sea, emissiveIntensity: 0.55 }} />
      <Sphere radius={52} position={[0, 10, -650]} material={{ color: C.sun, unlit: true }} />
      {([[-250, -580, 80, 130, C.far], [175, -590, 72, 110, C.far], [290, -570, 96, 130, C.far],
         [-330, -490, 60, 110, C.near], [-200, -480, 42, 80, C.near], [250, -480, 52, 90, C.near]] as const)
        .map(([x, z, h, r, color], i) => (
          <Cone key={`m${i}`} height={h} radius={r} position={[x, -7 + h / 2, z]} material={{ color, unlit: true }} />
        ))}
      {([[-70, 40, -400, 30], [80, 50, -440, 36], [-150, 60, -470, 30]] as const).map(([x, y, z, w], i) => (
        <Sphere key={`c${i}`} radius={1} position={[x, y, z]} scale={[w, w * 0.16, w * 0.45]} material={{ color: "#ffd9e4", unlit: true }} />
      ))}
    </>
  );
});

/**
 * The track: a static slab and rails, plus lane dashes and pink curbs in one
 * group that slides a segment toward the camera and snaps back (a treadmill).
 */
const Track = memo(function Track({ G, T }: { G: G; T: Tick }) {
  const slide = useAnimatedStyle(() => {
    if (T.value < 0) return {};
    return { position: [0, 0, G.value.dist % P] } as any;
  });
  const length = (SEGS + 2) * P;
  const mid = P - length / 2 + 4;
  const segs = Array.from({ length: SEGS + 1 }, (_, j) => P - j * P);
  const dash = { color: C.dash, emissive: "#ffffff", emissiveIntensity: 0.35 } as const;
  const curb = { color: C.curb, roughness: 0.35 } as const;
  return (
    <>
      <Box size={[4.8, 0.7, length]} position={[0, -0.35, mid]} cornerRadius={0.08} material={{ color: C.track, roughness: 0.55 }} />
      <Box size={[0.34, 0.12, length]} position={[-2.25, 0.06, mid]} material={{ color: C.band, roughness: 0.4 }} />
      <Box size={[0.34, 0.12, length]} position={[2.25, 0.06, mid]} material={{ color: C.band, roughness: 0.4 }} />
      <Group animatedStyle={slide}>
        {segs.flatMap((z, j) => [
          <Box key={`dl${j}`} size={[0.08, 0.02, P * 0.4]} position={[-LANE_W / 2, 0.006, z]} material={dash} />,
          <Box key={`dr${j}`} size={[0.08, 0.02, P * 0.4]} position={[LANE_W / 2, 0.006, z]} material={dash} />,
          <Box key={`cl${j}`} size={[0.35, 0.13, P / 2]} position={[-2.25, 0.065, z - P / 4]} material={curb} />,
          <Box key={`cr${j}`} size={[0.35, 0.13, P / 2]} position={[2.25, 0.065, z - P / 4]} material={curb} />,
        ])}
      </Group>
    </>
  );
});

/** Little islands with trees in the sea on one side, sliding by on their own period (two looks, alternating). */
const Scenery = memo(function Scenery({ G, T, side, period }: { G: G; T: Tick; side: number; period: number }) {
  const slide = useAnimatedStyle(() => {
    if (T.value < 0) return {};
    return { position: [0, 0, G.value.dist % period] } as any;
  });
  const items: { x: number; z: number; r: number; h: number; tree: ColorValue }[] = [];
  for (let i = 0; i < 6; i++) {
    const k = i % 2;
    items.push({ x: side * (k ? 13 : 8.5), z: 12 - (i * period) / 2 - (k ? 9 : 0), r: k ? 3.2 : 2.2, h: k ? 4.2 : 3, tree: k ? C.tree : "#5fd3a5" });
  }
  return (
    <Group animatedStyle={slide}>
      {items.flatMap((it, i) => [
        <Cylinder key={`i${i}`} radius={it.r} height={0.9} position={[it.x, -6.6, it.z]} material={{ color: C.island, roughness: 0.8 }} />,
        <Cone key={`t${i}`} radius={it.r * 0.45} height={it.h} position={[it.x, -6.15 + it.h / 2, it.z]} material={{ color: it.tree, roughness: 0.5 }} />,
      ])}
    </Group>
  );
});

/** How much a pooled thing has grown in (they pop up out of the track far ahead, with a little overshoot). */
function grow(ahead: number) {
  "worklet";
  const t = Math.max(0, Math.min(1, (AHEAD + 1 - ahead) / 7));
  const c = 1.7;
  return 1 + (c + 1) * Math.pow(t - 1, 3) + c * Math.pow(t - 1, 2);
}

const HIDDEN = { visible: false, position: [0, -40, 0] };

const Hurdle = memo(function Hurdle({ G, T, i }: { G: G; T: Tick; i: number }) {
  const style = useAnimatedStyle(() => {
    if (T.value < 0) return {};
    const g = G.value, o = g.hz[i];
    if (!o.on) return HIDDEN as any;
    const ahead = o.d - g.dist, s = grow(ahead);
    return { visible: true, position: [o.lane * LANE_W, (HURDLE_H / 2) * s, -ahead], scale: [1, Math.max(0.01, s), 1] } as any;
  });
  return <Box size={[1.12, HURDLE_H, HURDLE_D]} cornerRadius={0.14} animatedStyle={style} material={{ color: C.hurdle, roughness: 0.18, clearcoat: 1 }} />;
});

const Pillar = memo(function Pillar({ G, T, i }: { G: G; T: Tick; i: number }) {
  const style = useAnimatedStyle(() => {
    if (T.value < 0) return {};
    const g = G.value, o = g.pz[i];
    if (!o.on) return HIDDEN as any;
    const ahead = o.d - g.dist, s = grow(ahead);
    return { visible: true, position: [o.lane * LANE_W, (PILLAR_H / 2) * s, -ahead], scale: [1, Math.max(0.01, s), 1] } as any;
  });
  return <Box size={[PILLAR_W, PILLAR_H, PILLAR_D]} cornerRadius={0.22} animatedStyle={style} material={{ color: C.pillar, roughness: 0.2, clearcoat: 1 }} />;
});

/** A gem: a cube balanced on its corner, spinning and bobbing. */
const Gem = memo(function Gem({ G, T, i }: { G: G; T: Tick; i: number }) {
  const style = useAnimatedStyle(() => {
    if (T.value < 0) return {};
    const g = G.value, o = g.gm[i];
    if (!o.on) return HIDDEN as any;
    const ahead = o.d - g.dist, s = grow(ahead);
    return {
      visible: true,
      position: [o.lane * LANE_W, o.y + 0.34 + Math.sin(g.t * 4 + i) * 0.06, -ahead],
      rotation: [35.26, g.t * 170 + i * 25, 45],
      scale: s,
    } as any;
  });
  return <Box size={0.27} cornerRadius={0.02} animatedStyle={style}
    material={{ color: C.gem, emissive: "#ff9f1c", emissiveIntensity: 0.45, metallic: 0.5, roughness: 0.12, clearcoat: 1 }} />;
});

const ShieldPickup = memo(function ShieldPickup({ G, T }: { G: G; T: Tick }) {
  const style = useAnimatedStyle(() => {
    if (T.value < 0) return {};
    const g = G.value, o = g.sh;
    if (!o.on) return HIDDEN as any;
    const ahead = o.d - g.dist;
    return { visible: true, position: [o.lane * LANE_W, 0.6 + Math.sin(g.t * 3) * 0.1, -ahead], scale: grow(ahead) * (1 + Math.sin(g.t * 6) * 0.05) } as any;
  });
  return (
    <Group animatedStyle={style}>
      <Sphere radius={0.42} material={{ color: C.shield, opacity: 0.35, emissive: "#38e8ff", emissiveIntensity: 0.6, roughness: 0.05 }} />
      <Sphere radius={0.16} material={{ color: "#ffffff", emissive: "#bff8ff", emissiveIntensity: 1 }} />
    </Group>
  );
});

/** The marble: squash and lean on the outside, rolling inside; particle bursts ride along (they're emitted into the world). */
const Marble = memo(function Marble({ G, T }: { G: G; T: Tick }) {
  const body = useAnimatedStyle(() => {
    if (T.value < 0) return {};
    const g = G.value, s = g.sq;
    return {
      position: [g.x, R + g.y - s * R * (g.air ? 0 : 0.9), g.z],
      rotation: [0, 0, g.lean],
      scale: [1 + s * 0.5, 1 - s, 1 + s * 0.5],
    } as any;
  });
  const roll = useAnimatedStyle(() => {
    if (T.value < 0) return {};
    return { rotation: [-G.value.roll, 0, 0] } as any;
  });
  const bubble = useAnimatedStyle(() => {
    if (T.value < 0) return {};
    const g = G.value;
    return { scale: g.shield ? 1 + Math.sin(g.shieldT * 7) * 0.04 : 0.001 } as any;
  });
  return (
    <Group name="player" animatedStyle={body}>
      <Group animatedStyle={roll}>
        <Sphere radius={R} material={{ color: C.marble, roughness: 0.12, clearcoat: 1, metallic: 0.05 }} />
        <Cylinder radius={R + 0.006} height={0.1} material={{ color: C.band, roughness: 0.2, clearcoat: 1 }} />
        <Cylinder radius={R + 0.006} height={0.1} rotation={[90, 0, 0]} material={{ color: C.band, roughness: 0.2, clearcoat: 1 }} />
      </Group>
      <Sphere radius={0.62} animatedStyle={bubble} material={{ color: C.shield, opacity: 0.22, emissive: "#38e8ff", emissiveIntensity: 0.4, roughness: 0.05 }} />
      <Bursts />
    </Group>
  );
});

function Bursts() {
  const f = useStore(fx);
  return (
    <>
      <Particles preset="sparkles" colors={[C.gem, "#fff3b0"]} emitting={false} burst={f.gem} count={26}
        size={0.06} speed={2} lifeSpan={0.5} />
      <Particles preset="impact" colors={[C.marble, "#ffd1a8"]} emitting={false} burst={f.crash} count={90}
        size={0.09} speed={3} lifeSpan={0.7} />
      <Particles preset="sparks" colors={[C.shield, "#ffffff"]} emitting={false} burst={f.smash + f.shield} count={60}
        size={0.06} speed={2.5} lifeSpan={0.6} />
    </>
  );
}
