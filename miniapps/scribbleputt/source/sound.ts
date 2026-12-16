// Soft, papery sounds: pencil scratches (filtered noise) and marimba notes.
import { playSfx, playNote, playNotes, haptic } from "swiftjsx";

const PENTA = [60, 62, 64, 67, 69, 72, 74, 76, 79, 81, 84];

export function sfxScratch(volume: number) {
  "worklet";
  playSfx({ wave: "noise", from: 5200 + Math.random() * 800, to: 2600, duration: 0.07, volume: volume * 0.5 });
}

export function sfxPutt(power: number) {
  "worklet";
  playSfx({ wave: "noise", from: 2600, to: 900, duration: 0.05, volume: 0.45 });
  playNote(PENTA[Math.min(PENTA.length - 1, Math.floor(power * 6) + 1)], { instrument: "marimba", volume: 0.55, duration: 0.3 });
  haptic(power > 0.7 ? "medium" : "light");
}

export function sfxWall(speed: number) {
  "worklet";
  const k = Math.min(1, speed / 500);
  playNote(PENTA[Math.min(PENTA.length - 1, Math.floor(Math.random() * 4) + Math.floor(k * 5))] - 12, { instrument: "marimba", volume: 0.25 + k * 0.45, duration: 0.25 });
  playSfx({ wave: "noise", from: 3800, to: 1800, duration: 0.04, volume: 0.15 + k * 0.25 });
  if (k > 0.35) haptic(k > 0.7 ? "medium" : "light");
}

export function sfxBump() {
  "worklet";
  playSfx({ wave: "triangle", from: 260, to: 820, duration: 0.14, volume: 0.6 });
  playNote(84 + Math.floor(Math.random() * 3) * 2, { instrument: "bell", volume: 0.3, duration: 0.4 });
  haptic("rigid");
}

export function sfxSplash() {
  "worklet";
  playSfx({ wave: "noise", from: 1400, to: 120, duration: 0.45, volume: 0.55 });
  playSfx({ wave: "sine", from: 900, to: 180, duration: 0.25, volume: 0.35 });
  haptic("warning");
}

export function sfxBoost() {
  "worklet";
  playSfx({ wave: "triangle", from: 300, to: 1100, duration: 0.18, volume: 0.45 });
  playSfx({ wave: "noise", from: 1800, to: 5000, duration: 0.15, volume: 0.15 });
}

export function sfxWarp() {
  "worklet";
  playSfx({ wave: "sine", from: 1400, to: 300, duration: 0.3, vibrato: 2, vibratoRate: 18, volume: 0.45 });
  haptic("soft");
}

export function sfxSand() {
  "worklet";
  playSfx({ wave: "noise", from: 900, to: 400, duration: 0.25, volume: 0.25 });
}

export function sfxLip() {
  "worklet";
  playNote(55, { instrument: "marimba", volume: 0.5, duration: 0.2 });
  playSfx({ wave: "noise", from: 3000, to: 1500, duration: 0.05, volume: 0.25 });
}

export function sfxSink(ace: boolean) {
  "worklet";
  playSfx({ wave: "noise", from: 700, to: 200, duration: 0.12, volume: 0.5 });
  if (ace) {
    playNotes([
      { note: "C5", time: 0.05 }, { note: "E5", time: 0.13 }, { note: "G5", time: 0.21 }, { note: "C6", time: 0.29 },
      { note: "E6", time: 0.37 }, { note: "G6", time: 0.45, duration: 0.9 },
      { note: "C7", time: 0.45, duration: 0.9, instrument: "bell", volume: 0.4 },
    ], { instrument: "marimba", volume: 0.7 });
  } else {
    playNotes([{ note: "G5", time: 0.06 }, { note: "C6", time: 0.16 }, { note: "E6", time: 0.26, duration: 0.6 }], { instrument: "marimba", volume: 0.65 });
  }
  haptic("success");
}

export function sfxOut() {
  "worklet";
  playNotes([{ note: "E4" }, { note: "D4", time: 0.18 }, { note: "C4", time: 0.36, duration: 0.8 }], { instrument: "marimba", volume: 0.6 });
  haptic("error");
}
