// Beat Pad: a 16-step drum machine with a melody row and a playable keyboard.
// Tap cells to build a beat, press play, then play the keys on top (or turn
// on Rec to drop what you play into the loop). Every sound is made on the
// phone: drums and instruments through playNotes, ambience through useMusic.
import { useEffect, useRef, useState, type ReactNode } from "react";
import {
  Navigator, Screen, ToolbarItem, ScrollView, VStack, HStack, ZStack, Text, Image, Button, Slider, Spacer,
  RoundedRectangle, Circle, Rectangle, ParticleView, Menu,
  playNotes, playNote, useMusic, usePersistentState, haptic, toast, celebrate, type Note, type ColorValue,
} from "swiftjsx";
import { STEPS, TRACKS, PRESETS, INSTRUMENTS, VIBES, WHITE, BLACK, type Beat, type Track } from "./patterns";

const CELL = 24;
// Eight of them fit the card on the smallest phone.
const KEY_W = 36;
const KEY_GAP = 3;

export default function App() {
  const [beat, setBeat] = usePersistentState<Beat>("beat", PRESETS[0].beat);
  const [vibe, setVibe] = usePersistentState<"rain" | "ocean" | "fire" | "wind" | null>("vibe", null);
  const [playing, setPlaying] = useState(false);
  const [step, setStep] = useState(-1);
  const [kicks, setKicks] = useState(0);
  const [octave, setOctave] = useState(4);
  const [recording, setRecording] = useState(false);
  const [lastNote, setLastNote] = useState("A4");
  const [pressed, setPressed] = useState<string | null>(null);

  // It goes on with the phone locked, and the beat with it.
  useMusic(vibe, { volume: playing ? 0.35 : 0.2, background: true });

  // The sequencer reads the latest beat through a ref, so editing doesn't restart the clock.
  const latest = useRef(beat);
  useEffect(() => {
    latest.current = beat;
  }, [beat]);
  const currentStep = useRef(-1);

  useEffect(() => {
    if (!playing) {
      setStep(-1);
      currentStep.current = -1;
      return;
    }
    const seconds = 60 / beat.bpm / 4;
    const start = Date.now();
    let n = 0;
    let timer: ReturnType<typeof setTimeout>;
    const tick = () => {
      const s = n % STEPS;
      const b = latest.current;
      const notes: Note[] = [];
      for (const track of TRACKS) {
        if (b.drums[track.id][s]) notes.push({ note: track.id, instrument: "drums", volume: track.volume });
      }
      const note = b.melody[s];
      if (note) notes.push({ note, instrument: b.instrument, duration: seconds * 1.8, volume: 0.6 });
      if (notes.length) playNotes(notes);
      if (b.drums.kick[s]) setKicks((k) => k + 1);
      currentStep.current = s;
      setStep(s);
      n += 1;
      // Scheduled from the start time, so the tempo doesn't drift.
      timer = setTimeout(tick, Math.max(0, start + n * seconds * 1000 - Date.now()));
    };
    tick();
    return () => clearTimeout(timer);
  }, [playing, beat.bpm]);

  const toggleCell = (track: Track, i: number) => {
    const on = !beat.drums[track][i];
    setBeat({ ...beat, drums: { ...beat.drums, [track]: beat.drums[track].map((v, j) => (j === i ? on : v)) } });
    haptic("selection");
    if (on && !playing) playNote(track, { instrument: "drums" });
  };

  const toggleMelody = (i: number) => {
    const note = beat.melody[i] ? null : lastNote;
    setBeat({ ...beat, melody: beat.melody.map((v, j) => (j === i ? note : v)) });
    haptic("selection");
    if (note && !playing) playNote(note, { instrument: beat.instrument });
  };

  const press = (note: string) => {
    playNote(note, { instrument: beat.instrument, duration: 0.6 });
    setLastNote(note);
    setPressed(note);
    if (recording && playing && currentStep.current >= 0) {
      const at = currentStep.current;
      setBeat((b) => ({ ...b, melody: b.melody.map((v, j) => (j === at ? note : v)) }));
    }
  };

  const loadPreset = (index: number) => {
    setBeat(PRESETS[index].beat);
    haptic("light");
    toast(`${PRESETS[index].emoji} ${PRESETS[index].name}`);
  };

  const hits = TRACKS.reduce((sum, t) => sum + beat.drums[t.id].filter(Boolean).length, 0) + beat.melody.filter(Boolean).length;

  return (
    <Navigator>
      <Screen title="Beat Pad" preferredColorScheme="dark">
        <ZStack>
          <Rectangle fill={{ gradient: ["#231544", "#160e2c", "#0f0a1f"] }} ignoresSafeArea />
          <ParticleView preset="sparkles" burst={kicks} count={24} origin={[0.5, 0.22]} colors={["#f0abfc", "#fde68a", "#a5f3fc"]} ignoresSafeArea />
          <ScrollView>
            <VStack spacing={16} padding={16}>
              <Transport playing={playing} kicks={kicks} bpm={beat.bpm} hits={hits}
                onToggle={() => {
                  setPlaying(!playing);
                  haptic(playing ? "light" : "medium");
                }}
                onTempo={(bpm) => setBeat({ ...beat, bpm: Math.round(bpm) })} />

              <ScrollView axis="horizontal" showsIndicators={false}>
                <HStack spacing={8}>
                  {PRESETS.map((preset, i) => (
                    <Button key={preset.name} onPress={() => loadPreset(i)} pressedScale={0.94}>
                      <Text font="subheadline" fontWeight="semibold" foregroundStyle="white"
                        padding={{ horizontal: 14, vertical: 8 }} background="white/12" cornerRadius="capsule">
                        {`${preset.emoji} ${preset.name}`}
                      </Text>
                    </Button>
                  ))}
                </HStack>
              </ScrollView>

              <Card>
                <VStack spacing={7} alignment="leading">
                  {TRACKS.map((track) => (
                    <HStack key={track.id} spacing={6}>
                      <Text font="caption" fontWeight="bold" foregroundStyle={track.color} frame={{ width: 38, alignment: "leading" }}>
                        {track.label}
                      </Text>
                      <StepRow
                        values={beat.drums[track.id].map((on) => (on ? "" : null))}
                        color={track.color}
                        step={step}
                        onPress={(i) => toggleCell(track.id, i)}
                      />
                    </HStack>
                  ))}
                  <HStack spacing={6}>
                    <Text font="caption" fontWeight="bold" foregroundStyle="#f0abfc" frame={{ width: 38, alignment: "leading" }}>Tune</Text>
                    <StepRow values={beat.melody} color="#f0abfc" step={step} onPress={toggleMelody} />
                  </HStack>
                </VStack>
              </Card>

              <Card>
                <VStack spacing={12}>
                  <HStack spacing={8}>
                    <Menu title={INSTRUMENTS.find((i) => i.id === beat.instrument)?.label ?? "Sound"}
                      systemImage={INSTRUMENTS.find((i) => i.id === beat.instrument)?.icon ?? "music.note"} tint="white">
                      {INSTRUMENTS.map((instrument) => (
                        <Button key={instrument.id} title={instrument.label} systemImage={instrument.icon}
                          onPress={() => {
                            setBeat({ ...beat, instrument: instrument.id });
                            playNotes([{ note: "C4" }, { note: "E4", time: 0.08 }, { note: "G4", time: 0.16 }], { instrument: instrument.id });
                          }} />
                      ))}
                    </Menu>
                    <Spacer />
                    <Button systemImage="minus" title="" buttonStyle="bordered" tint="white" disabled={octave <= 2}
                      onPress={() => setOctave(octave - 1)} />
                    <Text font="headline" monospacedDigit foregroundStyle="white">{`C${octave}`}</Text>
                    <Button systemImage="plus" title="" buttonStyle="bordered" tint="white" disabled={octave >= 6}
                      onPress={() => setOctave(octave + 1)} />
                    <Button onPress={() => {
                      setRecording(!recording);
                      haptic("rigid");
                      if (!recording && !playing) toast("Press play, then play the keys", { systemImage: "record.circle" });
                    }}>
                      <HStack spacing={4} padding={{ horizontal: 10, vertical: 6 }} background={recording ? "red" : "white/12"} cornerRadius="capsule">
                        <Circle fill={recording ? "white" : "red"} frame={{ width: 9, height: 9 }}
                          keyframes={{ repeat: recording, steps: [{ opacity: 0.2, duration: 0.4 }, { opacity: 1, duration: 0.4 }] }} />
                        <Text font="caption" fontWeight="bold" foregroundStyle="white">REC</Text>
                      </HStack>
                    </Button>
                  </HStack>
                  <Keyboard octave={octave} pressed={pressed} onPress={press} />
                </VStack>
              </Card>

              <Card>
                <VStack spacing={10} alignment="leading">
                  <Text font="caption" fontWeight="bold" foregroundStyle="white/60" textCase="uppercase">Room tone</Text>
                  <Text font="caption" foregroundStyle="white/60">Keeps playing when your phone is locked</Text>
                  <HStack spacing={8}>
                    {VIBES.map((v) => (
                      <Button key={v.label} onPress={() => { setVibe(v.id); haptic("selection"); }} pressedScale={0.92}>
                        <VStack spacing={4} frame={{ width: 58, height: 54 }} background={vibe === v.id ? "#f0abfc" : "white/10"} cornerRadius={12}>
                          <Image systemName={v.icon} font="title3" foregroundStyle={vibe === v.id ? "#2e1065" : "white"} />
                          <Text font="caption2" fontWeight="semibold" foregroundStyle={vibe === v.id ? "#2e1065" : "white/80"}>{v.label}</Text>
                        </VStack>
                      </Button>
                    ))}
                  </HStack>
                </VStack>
              </Card>
            </VStack>
          </ScrollView>
        </ZStack>
        <ToolbarItem placement="primaryAction">
          <Menu systemImage="ellipsis.circle" title="">
            <Button title="Clear the beat" systemImage="trash" role="destructive" onPress={() => loadPreset(PRESETS.length - 1)} />
            <Button title="Surprise me" systemImage="dice" onPress={() => {
              setBeat(randomBeat(beat));
              celebrate("confetti", { emoji: "🎶" });
            }} />
          </Menu>
        </ToolbarItem>
      </Screen>
    </Navigator>
  );
}

function Card({ children }: { children: ReactNode }) {
  return (
    <VStack padding={14} frame={{ maxWidth: "infinity" }} background="ultraThinMaterial" cornerRadius={20} colorScheme="dark">
      {children}
    </VStack>
  );
}

function Transport({ playing, kicks, bpm, hits, onToggle, onTempo }: {
  playing: boolean; kicks: number; bpm: number; hits: number; onToggle: () => void; onTempo: (bpm: number) => void;
}) {
  return (
    <HStack spacing={16} padding={16} background="ultraThinMaterial" cornerRadius={24} colorScheme="dark">
      <Button onPress={onToggle} pressedScale={0.9}>
        <ZStack frame={{ width: 76, height: 76 }}>
          <Circle fill={{ gradient: playing ? ["#f472b6", "#a855f7"] : ["#a855f7", "#6366f1"] }}
            shadow={{ radius: playing ? 18 : 8, color: "#f472b6/60" }}
            keyframes={{ trigger: kicks, steps: [{ scale: 1.12, duration: 0.04 }, { scale: 1, duration: 0.22 }] }} />
          <Image systemName={playing ? "stop.fill" : "play.fill"} font={{ size: 30, weight: "bold" }} foregroundStyle="white"
            symbolEffect={{ type: "bounce", value: playing }} />
        </ZStack>
      </Button>
      <VStack spacing={6} alignment="leading">
        <HStack alignment="bottom" spacing={4}>
          <Text font={{ size: 40, weight: "heavy", design: "rounded" }} foregroundStyle="white" monospacedDigit
            contentTransition="numericText" animation="snappy">{String(bpm)}</Text>
          <Text font="headline" foregroundStyle="white/60" padding={{ bottom: 7 }}>BPM</Text>
        </HStack>
        <Slider value={bpm} min={60} max={170} step={1} onChange={onTempo} tint="#f0abfc" />
        <Text font="caption" foregroundStyle="white/60"
          textEffect={playing ? { type: "wave", amount: 0.6 } : undefined}>
          {playing ? `♪ ${hits} hits in the loop` : `${hits} hits · tap the grid to edit`}
        </Text>
      </VStack>
    </HStack>
  );
}

/** Sixteen cells; `values[i]` is null when off, else a label ("" for drums, the note for the melody). */
function StepRow({ values, color, step, onPress }: {
  values: (string | null)[]; color: ColorValue; step: number; onPress: (i: number) => void;
}) {
  return (
    <HStack spacing={0}>
      {values.map((value, i) => {
        const on = value != null;
        const now = i === step;
        return (
          <HStack key={i} spacing={0} padding={{ trailing: i % 4 === 3 ? 6 : 2 }}>
            <ZStack frame={{ maxWidth: "infinity", height: CELL }} onTapGesture={() => onPress(i)} contentShape="rectangle">
              <RoundedRectangle cornerRadius={5}
                fill={on ? color : i % 4 === 0 ? "white/18" : "white/9"}
                stroke={now ? "white" : undefined} lineWidth={now ? 2 : 0}
                opacity={on && step >= 0 && !now ? 0.75 : 1}
                scale={on && now ? 1.18 : 1}
                shadow={on && now ? { radius: 8, color } : undefined}
                animation={{ type: "spring", duration: 0.18 }} />
              {value ? (
                <Text font={{ size: 7, weight: "bold" }} foregroundStyle="black/70" minimumScaleFactor={0.5} lineLimit={1}>
                  {value.replace(/\d/, "")}
                </Text>
              ) : null}
            </ZStack>
          </HStack>
        );
      })}
    </HStack>
  );
}

function Keyboard({ octave, pressed, onPress }: { octave: number; pressed: string | null; onPress: (note: string) => void }) {
  const whites = [...WHITE.map((n) => `${n}${octave}`), `C${octave + 1}`];
  const blackW = KEY_W * 0.62;
  return (
    <ZStack alignment="topLeading" frame={{ height: 150 }}>
      <HStack spacing={KEY_GAP}>
        {whites.map((note) => (
          <VStack key={note} frame={{ width: KEY_W, height: 150 }} background={{ gradient: ["#ffffff", pressed === note ? "#f0abfc" : "#e5e7eb"] }}
            cornerRadius={{ bottomLeading: 8, bottomTrailing: 8 }} pressedScale={0.97} pressedOpacity={0.75}
            onPressIn={() => onPress(note)}>
            <Spacer />
            <Text font="caption2" fontWeight="semibold" foregroundStyle="black/45" padding={{ bottom: 8 }}>{note}</Text>
          </VStack>
        ))}
      </HStack>
      {BLACK.map((key) => {
        const note = `${key.name}${octave}`;
        return (
          <RoundedRectangle key={note} cornerRadius={{ bottomLeading: 6, bottomTrailing: 6 }}
            fill={{ gradient: pressed === note ? ["#a855f7", "#581c87"] : ["#374151", "#030712"] }}
            frame={{ width: blackW, height: 92 }}
            offset={{ x: (key.after + 1) * (KEY_W + KEY_GAP) - KEY_GAP / 2 - blackW / 2 }}
            pressedScale={0.96} onPressIn={() => onPress(note)} zIndex={1} />
        );
      })}
    </ZStack>
  );
}

function randomBeat(beat: Beat): Beat {
  const chance: Record<Track, number> = { kick: 0.3, snare: 0.15, hat: 0.55, clap: 0.1, tom: 0.08 };
  const scale = ["A4", "C5", "D5", "E5", "G5", "A5"];
  const drums = Object.fromEntries(
    TRACKS.map((t) => [t.id, Array.from({ length: STEPS }, (_, i) =>
      t.id === "kick" ? i % 4 === 0 || Math.random() < chance.kick / 2
        : t.id === "snare" ? i % 8 === 4 || Math.random() < chance.snare / 3
          : Math.random() < chance[t.id])]),
  ) as Record<Track, boolean[]>;
  const melody = Array.from({ length: STEPS }, (_, i) => (i % 2 === 0 && Math.random() < 0.45 ? scale[Math.floor(Math.random() * scale.length)] : null));
  return { ...beat, drums, melody };
}
