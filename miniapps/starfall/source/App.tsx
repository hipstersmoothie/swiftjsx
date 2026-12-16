// Starfall: tap above the planets to drop a comet. It bounces down through
// the field; stars it touches multiply what its cup is worth, and the vortex
// swallows it whole. Ten comets a game. Catch every star for a bonus and a
// new sky. Before the first game the sky plays itself (an attract mode).
import { useEffect, useRef, useState, type ReactNode } from "react";
import {
  VStack, HStack, ZStack, Text, Button, Spacer, Image,
  Scene2D, Sprite, Shape2D, Label2D, Particles2D,
  playSound, playNotes, playNote, useSong, haptic, playHaptics, celebrate, usePersistentState, type ColorValue, type Song,
} from "swiftjsx";
import { WIDTH, HEIGHT, PEGS, CUPS, CUP_W, CUP_TOP, COMETS_PER_GAME, layout, type Spot } from "./board";

type Phase = "title" | "playing" | "over";

/** Planets ring as comets bounce down: a pentatonic scale, higher at the top. */
const SCALE = ["E6", "D6", "C6", "A5", "G5", "E5", "D5", "C5", "A4", "G4", "E4", "D4", "C4"];
/** A slow, starry bed under the game. */
const SKY_SONG: Song = { bpm: 84, steps: 2, tracks: [
  { instrument: "sine", notes: "C5 E5 G5 B5 | A4 C5 E5 G5 | F4 A4 C5 E5 | G4 B4 D5 G5 ", volume: 0.3 },
  { instrument: "triangle", notes: "C3 - - - | A2 - - - | F2 - - - | G2 - - - ", volume: 0.5 },
] };
type Comet = { id: number; x: number; born: number };
type Burst = { n: number; x: number; y: number; color: ColorValue };
type Pop = { id: number; x: number; y: number; text: string; color: ColorValue };

export default function App() {
  const [phase, setPhase] = useState<Phase>("title");
  const [best, setBest] = usePersistentState("best", 0);
  const [score, setScore] = useState(0);
  const [left, setLeft] = useState(COMETS_PER_GAME);
  const [comets, setComets] = useState<Comet[]>([]);
  const [round, setRound] = useState(0);
  const [sky, setSky] = useState(() => layout(0));
  const [stars, setStars] = useState<Spot[]>(sky.stars);
  const [burst, setBurst] = useState<Burst>({ n: 0, x: 0, y: 0, color: "yellow" });
  const [pops, setPops] = useState<Pop[]>([]);
  const [newBest, setNewBest] = useState(false);
  const nextId = useRef(1);
  /** Stars each comet in flight has caught (its multiplier). */
  const caught = useRef(new Map<number, number>());
  const lastTick = useRef(0);
  const live = phase === "playing";
  // Juice: the field shakes for big landings and freezes for a beat on a big catch.
  const [shake, setShake] = useState(0);
  const [stop, setStop] = useState(0);
  const [muted, setMuted] = usePersistentState("muted", false);
  useSong(SKY_SONG, { volume: 0.22, playing: !muted && phase !== "title" });

  const drop = (x: number) => {
    const id = nextId.current++;
    caught.current.set(id, 0);
    setComets((all) => [...all.slice(-11), { id, x: Math.min(Math.max(x, 18), WIDTH - 18), born: Date.now() }]);
  };

  // Attract mode: the sky plays itself until someone taps Play.
  useEffect(() => {
    if (phase !== "title") return;
    const timer = setInterval(() => drop(30 + Math.random() * (WIDTH - 60)), 700);
    return () => clearInterval(timer);
  }, [phase]);

  // Comets stuck on a ledge for too long fizzle out.
  useEffect(() => {
    const timer = setInterval(() => {
      const now = Date.now();
      setComets((all) => all.filter((c) => now - c.born < 14000));
    }, 2000);
    return () => clearInterval(timer);
  }, []);

  // The game ends when the last comet has landed.
  useEffect(() => {
    if (phase === "playing" && left === 0 && comets.length === 0) {
      const record = score > best;
      setNewBest(record);
      if (record) {
        setBest(score);
        celebrate("confetti");
        void playHaptics("levelUp");
        playNotes([{ note: "C5" }, { note: "E5", time: 0.12 }, { note: "G5", time: 0.24 }, { note: "C6", time: 0.36, duration: 0.8 }], { instrument: "bell" });
      } else {
        playNotes([{ note: "G4" }, { note: "E4", time: 0.18 }, { note: "C4", time: 0.36, duration: 0.7 }], { instrument: "marimba" });
      }
      setPhase("over");
    }
  }, [phase, left, comets.length, score, best]);

  const remove = (comet: Comet) => {
    caught.current.delete(comet.id);
    setComets((all) => all.filter((c) => c.id !== comet.id));
  };

  const popText = (x: number, y: number, text: string, color: ColorValue) => {
    const id = nextId.current++;
    setPops((all) => [...all.slice(-5), { id, x, y, text, color }]);
    setTimeout(() => setPops((all) => all.filter((p) => p.id !== id)), 900);
  };

  const hit = (comet: Comet, name: string | null, at: { x: number; y: number }) => {
    if (!name) return;
    if (name.startsWith("p")) {
      // A planet: a soft tick, pitched by how far down it is.
      const now = Date.now();
      if (live && now - lastTick.current > 45) {
        lastTick.current = now;
        const step = Math.min(SCALE.length - 1, Math.max(0, Math.floor((at.y / HEIGHT) * SCALE.length)));
        playNote(SCALE[step], { instrument: "marimba", volume: 0.35, duration: 0.4 });
      }
      return;
    }
    if (name.startsWith("s")) {
      const star = stars.find((s) => s.id === name);
      if (!star) return;
      const remaining = stars.filter((s) => s.id !== name);
      setStars(remaining);
      setBurst({ n: burst.n + 1, x: star.x, y: star.y, color: "#fde047" });
      caught.current.set(comet.id, (caught.current.get(comet.id) ?? 0) + 1);
      if (live) {
        const streak = caught.current.get(comet.id) ?? 0;
        playSound("pickup", { pitch: 1 + streak * 0.12 });
        haptic(streak > 1 ? "medium" : "light");
        // Every catch past the first lands with a beat of hit-stop.
        if (streak > 1) setStop((n) => n + 1);
        popText(star.x, star.y - 24, `×${(caught.current.get(comet.id) ?? 0) + 1}`, "#fde047");
      }
      if (remaining.length === 0) {
        // A clear sky: bonus, fireworks, and a new layout.
        if (live) {
          setScore((s) => s + 500);
          popText(WIDTH / 2, 90, "+500 clear sky!", "#a5f3fc");
          celebrate("fireworks");
          void playHaptics("sparkle");
          playSound("powerUp");
        }
        const next = layout(round + 1);
        setRound(round + 1);
        setTimeout(() => {
          setSky(next);
          setStars(next.stars);
        }, 600);
      }
      return;
    }
    if (name.startsWith("v")) {
      remove(comet);
      setBurst({ n: burst.n + 1, x: sky.vortex.x, y: sky.vortex.y, color: "#c084fc" });
      if (live) {
        playSound("warp", { volume: 0.7 });
        haptic("warning");
        setShake((n) => n + 1);
        popText(sky.vortex.x, sky.vortex.y - 26, "swallowed", "#c084fc");
      }
      return;
    }
    if (name.startsWith("cup")) {
      const cup = Number(name.slice(3));
      const multiplier = (caught.current.get(comet.id) ?? 0) + 1;
      const points = CUPS[cup] * multiplier;
      remove(comet);
      const x = cup * CUP_W + CUP_W / 2;
      setBurst({ n: burst.n + 1, x, y: CUP_TOP + 30, color: CUPS[cup] >= 100 ? "#f472b6" : "#38bdf8" });
      if (live) {
        setScore((s) => s + points);
        popText(x, CUP_TOP - 14, `+${points}`, CUPS[cup] >= 100 ? "#f472b6" : "white");
        if (CUPS[cup] >= 100 || multiplier > 2) {
          playSound("success");
          haptic("success");
          setShake((n) => n + 1);
        } else {
          playSound("pop", { pitch: 0.9 + Math.random() * 0.2 });
          haptic("soft");
        }
      }
    }
  };

  const start = () => {
    caught.current.clear();
    const fresh = layout(round + 1);
    setRound(round + 1);
    setSky(fresh);
    setStars(fresh.stars);
    setComets([]);
    setScore(0);
    setLeft(COMETS_PER_GAME);
    setNewBest(false);
    setPhase("playing");
    playSound("powerUp", { volume: 0.6 });
    haptic("medium");
  };

  const tap = (at: { x: number; y: number }) => {
    if (phase !== "playing" || left === 0) return;
    drop(at.x);
    setLeft(left - 1);
    playSound("whoosh", { volume: 0.5, pitch: 1.2 + Math.random() * 0.2 });
    haptic("light");
  };

  return (
    <VStack spacing={12} padding={{ horizontal: 12, top: 8 }} frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "top" }}
      background={{ gradient: ["#020617", "#1e1b4b"] }} ignoresSafeArea={["bottom"]} preferredColorScheme="dark">
      <HStack spacing={10} frame={{ width: WIDTH }}>
        <VStack alignment="leading" spacing={0}>
          <Text font="caption2" fontWeight="bold" foregroundStyle="white/50">SCORE</Text>
          <Text font={{ size: 30, weight: "heavy", design: "rounded" }} foregroundStyle="white" monospacedDigit
            contentTransition="numericText" animation="snappy">{String(score)}</Text>
        </VStack>
        <Spacer />
        <HStack spacing={2}>
          {Array.from({ length: COMETS_PER_GAME }, (_, i) => (
            <Text key={i} font={{ size: 13 }} opacity={phase !== "playing" || i < left ? 1 : 0.15} animation="easeOut">☄️</Text>
          ))}
        </HStack>
        <Spacer />
        <VStack alignment="trailing" spacing={0}>
          <Text font="caption2" fontWeight="bold" foregroundStyle="white/50">BEST</Text>
          <Text font={{ size: 20, weight: "bold", design: "rounded" }} foregroundStyle="#fde047" monospacedDigit>{String(best)}</Text>
        </VStack>
        <Button onPress={() => setMuted(!muted)} accessibilityLabel={muted ? "Music on" : "Music off"} pressedScale={0.9}>
          <Image systemName={muted ? "speaker.slash.fill" : "music.note"} foregroundStyle="white/60" frame={{ width: 28, height: 28 }} />
        </Button>
      </HStack>

      <ZStack>
        <Scene2D frame={{ width: WIDTH, height: HEIGHT }} cornerRadius={24} bounds="walls" gravity={[0, 5.5]}
          shake={{ trigger: shake, amount: 7, duration: 0.35 }} hitStop={{ trigger: stop, duration: 0.08 }}
          background={{ gradient: ["#0b1026", "#1e1b4b", "#312e81"] }} onTap={tap}
          border={{ color: "white/10", width: 1 }}>
          <Particles2D preset="snow" pixel position={[WIDTH / 2, -10]} color="#ffffffb0" birthRate={4} size={2} zIndex={-1} />
          <Label2D text="tap up here to drop a comet" fontSize={12} color="#ffffff55" position={[WIDTH / 2, 40]}
            visible={phase === "playing" && left === COMETS_PER_GAME} />

          {PEGS.map((peg) => (
            <Sprite key={peg.id} name={peg.id} emoji={peg.emoji} size={26} position={[peg.x, peg.y]}
              physics={{ mode: "static", bounce: 0.45 }} />
          ))}
          {stars.map((star) => (
            <Sprite key={star.id} name={star.id} emoji="⭐️" size={22} position={[star.x, star.y]}
              physics={{ mode: "static", sensor: true }} />
          ))}
          <Sprite key={sky.vortex.id} name={sky.vortex.id} emoji="🌀" size={30} position={[sky.vortex.x, sky.vortex.y]}
            physics={{ mode: "static", sensor: true, shape: "circle" }} />
          <Particles2D key={`vfx-${sky.vortex.id}`} preset="sparkles" color="#c084fc" birthRate={10} position={[sky.vortex.x, sky.vortex.y]} />

          {CUPS.slice(1).map((_, i) => (
            <Shape2D key={`wall${i}`} shape="capsule" size={[6, 70]} position={[(i + 1) * CUP_W, HEIGHT - 35]}
              color="#ffffff40" physics="static" />
          ))}
          {CUPS.map((points, i) => (
            <Shape2D key={`cup${i}`} name={`cup${i}`} shape="rect" size={[CUP_W - 10, 22]} cornerRadius={6}
              position={[i * CUP_W + CUP_W / 2, HEIGHT - 12]}
              color={points >= 100 ? "#f472b655" : points >= 25 ? "#38bdf840" : "#ffffff20"}
              physics={{ mode: "static", sensor: true }} />
          ))}
          {CUPS.map((points, i) => (
            <Label2D key={`label${i}`} text={String(points)} fontSize={16} fontWeight="heavy"
              color={points >= 100 ? "#f472b6" : points >= 25 ? "#7dd3fc" : "#ffffff99"}
              position={[i * CUP_W + CUP_W / 2, HEIGHT - 44]} />
          ))}

          {comets.map((comet) => (
            <Sprite key={comet.id} name="comet" emoji="☄️" size={24} position={[comet.x, 22]}
              physics={{ mode: "dynamic", bounce: 0.5, friction: 0.05 }}
              onContact={(other) => hit(comet, other.name, other)} />
          ))}

          {burst.n > 0 && <Particles2D key={`b${burst.n}`} preset="explosion" color={burst.color} position={[burst.x, burst.y]} zIndex={5} />}
          {pops.map((pop) => (
            <Label2D key={pop.id} text={pop.text} fontSize={18} fontWeight="heavy" color={pop.color} position={[pop.x, pop.y]} zIndex={6} />
          ))}
        </Scene2D>

        {phase === "title" && (
          <Card>
            <Text font={{ size: 44, weight: "black", design: "rounded" }} foregroundStyle={{ gradient: ["#fde047", "#f472b6", "#a78bfa"] }}
              textEffect={{ type: "wave", amount: 0.8 }}>STARFALL</Text>
            <Text font="subheadline" foregroundStyle="white/80" textAlignment="center">
              Tap to drop comets through the planets. Every ⭐️ a comet touches multiplies its cup. Dodge the 🌀.
            </Text>
            <PlayButton title="Play" onPress={start} />
          </Card>
        )}
        {phase === "over" && (
          <Card>
            <Text font="headline" foregroundStyle="white/70">Out of comets</Text>
            <Text font={{ size: 56, weight: "black", design: "rounded" }} foregroundStyle="white" monospacedDigit>{String(score)}</Text>
            {newBest ? (
              <Text font="title3" fontWeight="heavy" textEffect={{ type: "rainbow" }}>New best!</Text>
            ) : (
              <Text font="subheadline" foregroundStyle="white/60">{`Best ${best}`}</Text>
            )}
            <PlayButton title="Play again" onPress={start} />
          </Card>
        )}
      </ZStack>
    </VStack>
  );
}

function Card({ children }: { children: ReactNode }) {
  return (
    <VStack spacing={14} padding={24} frame={{ width: 300 }} background="ultraThinMaterial" cornerRadius={28}
      shadow={{ radius: 30, y: 10, color: "black/50" }} colorScheme="dark"
      initial={{ opacity: 0, scale: 0.9 }} initialAnimation="bouncy">
      {children}
    </VStack>
  );
}

function PlayButton({ title, onPress }: { title: string; onPress: () => void }) {
  return (
    <Button onPress={onPress} pressedScale={0.94}>
      <HStack spacing={8} padding={{ horizontal: 28, vertical: 12 }} background={{ gradient: ["#f472b6", "#8b5cf6"] }} cornerRadius="capsule">
        <Image systemName="play.fill" foregroundStyle="white" />
        <Text font="headline" foregroundStyle="white">{title}</Text>
      </HStack>
    </Button>
  );
}
