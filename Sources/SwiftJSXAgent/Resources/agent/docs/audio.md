# Sound, music, the microphone and speech

Built-in sounds are made on the phone: no files, no network, no permission. Use them for games, buttons, timers and instruments.

```tsx
import { useState } from "react";
import { VStack, HStack, Button, Text, playSound, playNote, playNotes, useMusic, useMicrophone, useAnimatedStyle } from "swiftjsx";

export default function App() {
  const [rain, setRain] = useState(false);
  useMusic(rain ? "rain" : null, { volume: 0.6 });   // loops while mounted, fades in and out
  const mic = useMicrophone({ active: false });        // set active to listen ("microphone" permission)
  return (
    <VStack spacing={16} padding={20}>
      <Button title="Coin" onPress={() => playSound("coin", { pitch: 0.9 + Math.random() * 0.2 })} />
      <HStack>
        {["C4", "D4", "E4", "G4", "A4"].map((n) => (
          <Button key={n} title={n} onPress={() => playNote(n, { instrument: "marimba" })} />
        ))}
      </HStack>
      <Button title="Jingle" onPress={() => playNotes(
        [{ note: "C5" }, { note: "E5", time: 0.15 }, { note: "G5", time: 0.3 }, { note: "C6", time: 0.45, duration: 0.6 }],
        { instrument: "bell" })} />
      <Button title={rain ? "Stop rain" : "Rain"} onPress={() => setRain(!rain)} />
    </VStack>
  );
}
```

- **Effects** (`playSound(name)`): tap, click, pop, bubble, coin, jump, laser, explosion, hit, powerUp, success, error, whoosh, tick, bell, notify, kick, snare, hat, clap. It plays at once and returns `{ stop(), setVolume(v), finished }`. Options: `volume` 0…1, `pitch` (2 is an octave up: vary it slightly so repeats sound alive), `pan` -1…1, `loop`.
- **Notes** (`playNotes(notes, { instrument })`, `playNote("C4")`): `note` is "C4" (middle C), "F#3", "Bb5" or a MIDI number; `time` and `duration` are in seconds (a tempo: `time = beat * 60 / bpm`). The instruments are piano, sine, square, triangle, saw, pluck, bell, organ, bass, marimba and drums. With `instrument: "drums"`, the notes are "kick", "snare", "hat", "clap" and "tom". Each note can set its own instrument and volume, so a whole song with drums can be one call.
- **Music** (`useMusic(source, { volume, playing })`, or `music.play/stop/setVolume`): one looping track. The built-in beds are rain, ocean, wind, fire, white, pink and brown (noise for focus or sleep). An https URL also works (mp3/m4a; its host goes in the manifest's `network`) and is streamed.
- **8-bit**: `playSound` also has chiptune effects: blip, select, shoot, hurt, pickup, land, dash, zap, boom, win, lose, step, spring, door, warp. `playSfx({ wave: "square" | "pulse" | "triangle" | "saw" | "sine" | "noise", from: 880, to: 220, duration: 0.2, arpeggio: [0, 4, 7], vibrato, duty, crush, volume })` designs your own (sweeps, lasers, jingles).
- **Songs** (`useSong(song, { volume, playing })` loops one, `playSong(song)` plays it once, e.g. a jingle): a step sequencer, `{ bpm: 140, steps: 4 (per beat), swing, tracks: [{ instrument: "pulse" | "square" | "triangle" | "noise" | "saw" | any instrument, notes: "C5 - E5 . G5 - | A5 - G5 -", volume, octave }] }`.
  - `-` holds the note, `.` is a rest, `C4+E4+G4` is a chord, and `|` is just for reading.
  - A drums track uses k (kick), s (snare), h (hat), o (open hat), c (clap) and t (tom).
  - The classic 8-bit band: a pulse lead, a triangle bass, a noise or drums beat. Loops are seamless, up to 90 s.
- Sounds work from game-loop worklets too (Canvas `update`, `useFrameCallback`): `playSound`, `playSfx`, `playNote`, `playNotes`.
- **Sound files**: `playSound("https://…/boom.mp3")` works if the host is in `network`; call `preloadSounds([...])` first to avoid a delay. Prefer built-ins.
- **Several beds at once** (a sound mixer: rain with waves and wind): `useMusic` is one track, so give each its own looping sound, and keep it to change its volume: `const rain = playSound("rain", { loop: true, volume: 0.6, background: true })`, `rain.setVolume(0.3)`, `rain.stop()`. Stop them in an effect's cleanup.
- Sounds follow the silent switch, stop when the phone locks, and mix with the person's music. For something people listen to with the phone locked (white noise, a meditation, a practice track), pass `background: true` to `playSound`, `useMusic`, `useSong` or `music.play`: it goes on with the phone locked and ignores the silent switch, and timers (`setTimeout`, to turn it off after 30 minutes) run on while it plays. Not for effects and games. A timer that's silent until it beeps can't beep on a locked phone: schedule a notification for the end (docs "notifications").
- Up to 16 play at once. Loops go on by themselves after a call or when headphones come out.

## Microphone ("microphone" permission)

```tsx
const mic = useMicrophone();   // asks the first time
const bar = useAnimatedStyle(() => ({ frame: { width: 20, height: 10 + mic.value.level * 200 } }));
// mic.value: { level 0…1, pitch Hz (0 when there's no clear note), note "A4", cents -50…50 }; mic.error says why it isn't on
```

`mic.value` updates about 20 times a second, so read it in `useAnimatedStyle` or `<Canvas>`. To show it as text, use `useDerivedValue` or a 100 ms interval. `pitch`, `note` and `cents` are enough for a tuner or a singing game.

Recording: `const rec = useRecorder()` gives `rec.recording`, `rec.seconds`, `await rec.start()`, and `const clip = await rec.stop()`, which returns `{ uri, duration }`. `uri` is an m4a `data:` URL. Play it with `playSound(clip.uri)` and keep it in state or storage (about 0.5 MB a minute). Recordings are up to 10 minutes.

## Speech to text ("speech" permission)

```tsx
const { transcript, listening, start, stop, error } = useSpeechRecognition({ onFinal: (text) => addNote(text) });
<Button title={listening ? "Stop" : "Talk"} onPress={listening ? stop : start} />
<Text>{transcript}</Text>
```

It runs on the phone where it can, so it works offline. `language` is a code like "en-US" or "fr-FR". The simulator has no microphone: show `error`. To read text aloud, use `speech.speak(text)`.
