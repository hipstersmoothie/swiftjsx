// Duskroll's music: a dreamy F – Em – Dm – C progression. The title plays it
// slow and soft; a run plays it faster with a lead and a beat.
import type { Song } from "swiftjsx";

const BASS =
  "F2 - F3 - F2 - F3 - F2 - F3 - F2 - F3 - | E2 - E3 - E2 - E3 - E2 - E3 - E2 - E3 - |" +
  "D2 - D3 - D2 - D3 - D2 - D3 - D2 - D3 - | C2 - C3 - C2 - C3 - C2 - C3 - G2 - B2 - ";

const ARP =
  "F4 - A4 - C5 - E5 - C5 - A4 - F4 - A4 - | E4 - G4 - B4 - D5 - B4 - G4 - E4 - G4 - |" +
  "D4 - F4 - A4 - C5 - A4 - F4 - D4 - F4 - | C4 - E4 - G4 - B4 - G4 - E4 - C4 - E4 - ";

const LEAD =
  "A5 - - - C6 - A5 - G5 - - - F5 - G5 - | G5 - - - - - E5 - D5 - E5 - G5 - - - |" +
  "F5 - - - A5 - F5 - E5 - - - D5 - E5 - | E5 - - - - - - - . . . . . . . . |" +
  "A5 - - - C6 - A5 - G5 - - - A5 - C6 - | D6 - - - B5 - G5 - E5 - - - G5 - - - |" +
  "F5 - A5 - C6 - A5 - G5 - F5 - E5 - D5 - | C5 - - - - - - - - - - - . . . . ";

export const RUN_SONG: Song = {
  bpm: 124,
  tracks: [
    { instrument: "bass", notes: BASS, volume: 0.55 },
    { instrument: "pluck", notes: ARP, volume: 0.3 },
    { instrument: "pulse", notes: LEAD, volume: 0.22 },
    { instrument: "drums", notes: "k . h . s . h . k . h k s . h o", volume: 0.45 },
  ],
};

export const TITLE_SONG: Song = {
  bpm: 96,
  tracks: [
    { instrument: "bass", notes: BASS, volume: 0.45 },
    { instrument: "marimba", notes: ARP, volume: 0.32 },
    { instrument: "bell", notes: "A5 - - - - - - - - - - - - - - - | G5 - - - - - - - - - - - - - - - | F5 - - - - - - - - - - - - - - - | E5 - - - - - - - G5 - - - - - - - ", volume: 0.14 },
    { instrument: "drums", notes: "k . . . o . . . s . . . o . . . ", volume: 0.3 },
  ],
};

export const OVER_SONG: Song = {
  bpm: 80,
  tracks: [
    { instrument: "bass", notes: "F2 - - - - - - - E2 - - - - - - - D2 - - - - - - - C2 - - - - - - - ", volume: 0.4 },
    { instrument: "marimba", notes: "F4 . A4 . C5 . . . E4 . G4 . B4 . . . D4 . F4 . A4 . . . C4 . E4 . G4 . . . ", volume: 0.28 },
  ],
};
