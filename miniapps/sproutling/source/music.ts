// Sproutling's chiptunes: one per stage. Each token is an eighth note (steps: 2).
import type { Song } from "swiftjsx";

/** Sunny Meadow (and the title): bright, bouncy C major. */
const meadow: Song = {
  bpm: 138,
  steps: 2,
  swing: 0.12,
  tracks: [
    {
      instrument: "pulse",
      volume: 0.55,
      notes: `E5 G5 C6 G5 A5 - G5 E5 | F5 A5 D6 A5 G5 - - . | E5 G5 C6 G5 A5 - C6 A5 | G5 F5 E5 D5 C5 - - . |
              A5 - A5 G5 F5 - E5 F5 | G5 - E5 C5 D5 - - . | A5 - A5 G5 F5 - A5 B5 | C6 - G5 E5 C5 - - . |`,
    },
    {
      instrument: "square",
      volume: 0.18,
      notes: `C5 . E5 . C5 . E5 . | C5 . F5 . B4 . D5 . | C5 . E5 . C5 . E5 . | B4 . D5 . E5 . G4 . |
              C5 . F5 . C5 . F5 . | C5 . E5 . B4 . D5 . | C5 . F5 . B4 . D5 . | E5 . C5 . G4 . . . |`,
    },
    {
      instrument: "triangle",
      volume: 0.7,
      notes: `C3 - G3 - C3 - G3 - | F2 - C3 - G2 - D3 - | C3 - G3 - C3 - G3 - | G2 - D3 - C3 - G2 - |
              F2 - C3 - F2 - C3 - | C3 - G3 - C3 - G3 - | F2 - C3 - G2 - D3 - | C3 - G3 - C3 - - - |`,
    },
    { instrument: "drums", volume: 0.45, notes: "k . h k s . h . | k . h k s . h h |" },
  ],
};

/** Hollow Caves: A minor, slower, echoing. */
const hollow: Song = {
  bpm: 112,
  steps: 2,
  tracks: [
    {
      instrument: "pulse",
      volume: 0.5,
      notes: `A4 - C5 E5 D5 - C5 B4 | C5 - A4 - - - . . | G4 - B4 D5 C5 - B4 G4 | A4 - - - E4 - . . |
              F4 - A4 C5 B4 - A4 G4 | A4 - C5 - E5 - . . | D5 - C5 B4 C5 - B4 G#4 | A4 - - - - - . . |`,
    },
    {
      instrument: "pulse",
      volume: 0.14,
      notes: `. A4 - C5 E5 D5 - C5 | B4 C5 - A4 - - - . | . G4 - B4 D5 C5 - B4 | G4 A4 - - - E4 - . |
              . F4 - A4 C5 B4 - A4 | G4 A4 - C5 - E5 - . | . D5 - C5 B4 C5 - B4 | G#4 A4 - - - - - . |`,
    },
    {
      instrument: "triangle",
      volume: 0.75,
      notes: `A2 - E3 - A2 - E3 - | A2 - E3 - A2 - E3 - | G2 - D3 - G2 - D3 - | A2 - E3 - A2 - E3 - |
              F2 - C3 - F2 - C3 - | A2 - E3 - A2 - E3 - | E2 - B2 - E2 - G#2 - | A2 - E3 - A2 - - - |`,
    },
    { instrument: "drums", volume: 0.35, notes: "k . . o s . . o | k . k o s . . o |" },
  ],
};

/** Sunset Canopy: quick D major, the last push. */
const canopy: Song = {
  bpm: 152,
  steps: 2,
  tracks: [
    {
      instrument: "pulse",
      volume: 0.55,
      notes: `D5 F#5 A5 D6 C#6 A5 F#5 A5 | B5 - A5 F#5 G5 - E5 . | D5 F#5 A5 D6 E6 D6 C#6 A5 | B5 - C#6 - D6 - - . |
              G5 - B5 G5 A5 - F#5 D5 | E5 F#5 G5 E5 F#5 - D5 . | G5 - B5 D6 C#6 - A5 F#5 | E5 - C#5 - D5 - - . |`,
    },
    {
      instrument: "square",
      volume: 0.16,
      notes: `F#4 . A4 . F#4 . A4 . | G4 . B4 . A4 . C#5 . | F#4 . A4 . F#4 . A4 . | G4 . A4 . F#4 . . . |
              G4 . B4 . F#4 . A4 . | G4 . B4 . F#4 . A4 . | G4 . B4 . A4 . C#5 . | G4 . A4 . F#4 . . . |`,
    },
    {
      instrument: "triangle",
      volume: 0.7,
      notes: `D3 - A3 - D3 - A3 - | G2 - D3 - A2 - E3 - | D3 - A3 - D3 - A3 - | G2 - A2 - D3 - - - |
              G2 - D3 - G2 - D3 - | D3 - A3 - D3 - A3 - | G2 - D3 - A2 - E3 - | A2 - A2 - D3 - - - |`,
    },
    { instrument: "drums", volume: 0.45, notes: "k h s h k k s h | k h s h k k s s |" },
  ],
};

/** The ending: the meadow tune, slower and sweeter. */
const win: Song = { ...meadow, bpm: 112, swing: 0.2 };

export const SONGS: Record<string, Song> = { meadow, hollow, canopy, win };
