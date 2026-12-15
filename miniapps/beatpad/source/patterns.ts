// The beat: five drum tracks and a melody over 16 steps (sixteenth notes),
// and the built-in patterns. Patterns are written as strings ("x...x...")
// so they read like a drum machine's grid.
import type { ColorValue, Instrument } from "swiftjsx";

export const STEPS = 16;

export type Track = "kick" | "snare" | "hat" | "clap" | "tom";

export const TRACKS: { id: Track; label: string; color: ColorValue; volume: number }[] = [
  { id: "kick", label: "Kick", color: "#fb7185", volume: 1 },
  { id: "snare", label: "Snare", color: "#fbbf24", volume: 0.8 },
  { id: "hat", label: "Hat", color: "#34d399", volume: 0.45 },
  { id: "clap", label: "Clap", color: "#60a5fa", volume: 0.7 },
  { id: "tom", label: "Tom", color: "#c084fc", volume: 0.7 },
];

export type Beat = {
  bpm: number;
  drums: Record<Track, boolean[]>;
  /** A note per step ("A4") or null. */
  melody: (string | null)[];
  instrument: Instrument;
};

const row = (s: string) => Array.from({ length: STEPS }, (_, i) => s[i] === "x");
const tune = (notes: string) => {
  const parts = notes.split(" ");
  return Array.from({ length: STEPS }, (_, i) => (parts[i] && parts[i] !== "." ? parts[i] : null));
};

export const PRESETS: { name: string; emoji: string; beat: Beat }[] = [
  {
    name: "Night Drive",
    emoji: "🌃",
    beat: {
      bpm: 96,
      instrument: "pluck",
      drums: {
        kick: row("x.....x...x....."),
        snare: row("....x.......x..."),
        hat: row("x.x.x.x.x.x.x.xx"),
        clap: row("............x..."),
        tom: row("...............x"),
      },
      melody: tune("A4 . C5 . E5 . . D5 . . C5 . A4 . G4 ."),
    },
  },
  {
    name: "Four on the Floor",
    emoji: "🪩",
    beat: {
      bpm: 124,
      instrument: "saw",
      drums: {
        kick: row("x...x...x...x..."),
        snare: row("................"),
        hat: row("..x...x...x...x."),
        clap: row("....x.......x..."),
        tom: row("................"),
      },
      melody: tune("C4 . . C4 . . Eb4 . . . G4 . Bb3 . . ."),
    },
  },
  {
    name: "Boom Bap",
    emoji: "📻",
    beat: {
      bpm: 88,
      instrument: "piano",
      drums: {
        kick: row("x......x..x....."),
        snare: row("....x.......x..."),
        hat: row("x.x.x.x.x.x.x.x."),
        clap: row("................"),
        tom: row("..............x."),
      },
      melody: tune("E4 . . . G4 . . . B4 . . A4 . . G4 ."),
    },
  },
  {
    name: "Island",
    emoji: "🏝️",
    beat: {
      bpm: 100,
      instrument: "marimba",
      drums: {
        kick: row("x...x...x...x..."),
        snare: row("...x..x....x..x."),
        hat: row("x.x.x.x.x.x.x.x."),
        clap: row("................"),
        tom: row("......x.......x."),
      },
      melody: tune("G4 . B4 D5 . B4 . G4 A4 . C5 . B4 . G4 ."),
    },
  },
  {
    name: "Blank",
    emoji: "✏️",
    beat: {
      bpm: 110,
      instrument: "piano",
      drums: { kick: row(""), snare: row(""), hat: row(""), clap: row(""), tom: row("") },
      melody: tune(""),
    },
  },
];

export const INSTRUMENTS: { id: Instrument; label: string; icon: string }[] = [
  { id: "piano", label: "Piano", icon: "pianokeys" },
  { id: "pluck", label: "Pluck", icon: "guitars" },
  { id: "marimba", label: "Marimba", icon: "music.note" },
  { id: "bell", label: "Bell", icon: "bell" },
  { id: "organ", label: "Organ", icon: "music.quarternote.3" },
  { id: "saw", label: "Saw", icon: "waveform.path" },
  { id: "square", label: "Square", icon: "square.dashed" },
  { id: "bass", label: "Bass", icon: "speaker.wave.3" },
];

/** One octave of keys from C, with the black keys after the white key they follow. */
export const WHITE = ["C", "D", "E", "F", "G", "A", "B"];
export const BLACK: { after: number; name: string }[] = [
  { after: 0, name: "C#" },
  { after: 1, name: "D#" },
  { after: 3, name: "F#" },
  { after: 4, name: "G#" },
  { after: 5, name: "A#" },
];

export const VIBES: { id: "rain" | "ocean" | "fire" | "wind" | null; label: string; icon: string }[] = [
  { id: null, label: "Dry", icon: "speaker.slash" },
  { id: "rain", label: "Rain", icon: "cloud.rain" },
  { id: "ocean", label: "Ocean", icon: "water.waves" },
  { id: "fire", label: "Fire", icon: "flame" },
  { id: "wind", label: "Wind", icon: "wind" },
];
