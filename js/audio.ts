// Sound: built-in effects and instruments (made on the phone, no files),
// sounds from URLs, one music track, the microphone (level and pitch),
// recording, and speech recognition.
//
//   playSound("coin");
//   playNotes([{ note: "C4" }, { note: "E4", time: 0.2 }, { note: "G4", time: 0.4 }], { instrument: "piano" });
//   useMusic("rain", { volume: 0.5 });
//   const mic = useMicrophone();          // mic.value.level, .pitch, .note
//   const { transcript, start } = useSpeechRecognition();

import { useCallback, useEffect, useRef, useState } from "react";
import { nativeCall } from "./renderer";
import { listen } from "./services";
import { useSharedValue, type SharedValue } from "./worklets";

/** Built-in sound effects, made on the phone (no network, no files). */
export type SoundEffect =
  | "tap" | "click" | "pop" | "bubble" | "coin" | "jump" | "laser" | "explosion" | "hit" | "powerUp"
  | "success" | "error" | "whoosh" | "tick" | "bell" | "notify" | "kick" | "snare" | "hat" | "clap"
  // 8-bit
  | "blip" | "select" | "shoot" | "hurt" | "pickup" | "land" | "dash" | "zap" | "boom" | "win" | "lose" | "step" | "spring" | "door" | "warp";

/** Built-in looping beds for music/ambience (`useMusic("rain")`). */
export type AmbientSound = "white" | "pink" | "brown" | "rain" | "ocean" | "wind" | "fire";

/** A built-in name, an https URL (mp3, m4a, wav; in the manifest's `network`), or a recording's `data:` URL. */
export type SoundSource = SoundEffect | AmbientSound | (string & {});

export type Instrument =
  | "piano" | "sine" | "square" | "pulse" | "triangle" | "saw" | "noise" | "pluck" | "bell" | "organ" | "bass" | "marimba" | "drums";

export type PlayOptions = {
  /** 0…1 (default 1). */
  volume?: number;
  /** Speed and pitch together: 2 is an octave up, 0.5 an octave down (0.25…4, default 1). Vary it a little so repeats don't sound robotic. */
  pitch?: number;
  /** -1 (left) … 1 (right). */
  pan?: number;
  /** Repeat until `stop()`. */
  loop?: boolean;
  /** Goes on when the phone is locked or the person leaves gadg.at, and plays with the silent switch on (white noise, a meditation). Off by default. */
  background?: boolean;
};

/** A sound that's playing. */
export type Playing = {
  stop(): void;
  setVolume(volume: number): void;
  /** Resolves "finished" when it plays out, "stopped" if stopped (or cut off: 16 sounds play at once, the oldest gives way). */
  finished: Promise<"finished" | "stopped">;
};

let nextSound = 1;

function playing(command: string, args: Record<string, unknown>): Playing {
  const id = nextSound++;
  const finished = (nativeCall(command, { ...args, id }) as Promise<"finished" | "stopped">).catch((error) => {
    console.warn(String(error?.message ?? error));
    return "stopped" as const;
  });
  return {
    stop: () => void nativeCall("soundStop", { id }),
    setVolume: (volume) => void nativeCall("soundVolume", { id, volume }),
    finished,
  };
}

/**
 * Plays a sound right away (no await needed). Up to 16 at once.
 * A URL sound loads the first time it plays: `preloadSounds` first for no delay.
 */
export function playSound(source: SoundSource, options: PlayOptions = {}): Playing {
  return playing("soundPlay", { ...options, source });
}

/** Loads and decodes sounds ahead of time. Resolves with the ones that failed. */
export async function preloadSounds(sources: SoundSource[]): Promise<{ source: string; error: string }[]> {
  const result = (await nativeCall("soundPreload", { sources })) as { failed: { source: string; error: string }[] };
  return result.failed;
}

/** Stops every sound (not the music). */
export function stopAllSounds(): void {
  void nativeCall("soundStop", {});
}

export type Note = {
  /** "C4" (middle C), "F#3", "Bb5", or a MIDI number (60). With `instrument: "drums"`: "kick", "snare", "hat", "clap", "tom". */
  note: string | number;
  /** Seconds from the start (default 0). */
  time?: number;
  /** Seconds held (default from options, else 0.4). */
  duration?: number;
  instrument?: Instrument;
  /** 0…1. */
  volume?: number;
};

/**
 * Plays notes (a melody, chords, a beat) as one sound. Times are in seconds:
 * for a tempo, `time: beat * 60 / bpm`. Up to 4000 notes and 2 minutes.
 */
export function playNotes(
  notes: Note[],
  options: PlayOptions & { instrument?: Instrument; duration?: number } = {},
): Playing {
  return playing("notesPlay", { ...options, notes });
}

/** One note now (a piano key): `playNote("C4", { instrument: "piano" })`. */
export function playNote(note: string | number, options: PlayOptions & { instrument?: Instrument; duration?: number } = {}): Playing {
  return playNotes([{ note }], options);
}

/**
 * A sound effect described by its numbers (like the sfxr tools): a wave whose
 * pitch slides `from` → `to` over `duration` seconds. Pitches are Hz or note
 * names. Same numbers, same sound, so keep a few as constants.
 *
 *   playSfx({ wave: "square", from: 220, to: 880, duration: 0.25 })         // power-up rise
 *   playSfx({ wave: "noise", from: 800, to: 60, duration: 0.5, crush: 5 })  // crunchy explosion
 *   playSfx({ wave: "pulse", from: "C6", arpeggio: [0, 4, 7], duration: 0.2 })
 */
export type Sfx = {
  /** "square" (default), "pulse" (thin), "triangle" (soft), "saw" (buzzy), "sine", "noise" (hits, explosions). */
  wave?: "square" | "pulse" | "triangle" | "saw" | "sine" | "noise";
  /** Start pitch: Hz or a note ("C5"). Default 440. For noise, lower is rumblier. */
  from?: number | string;
  /** End pitch (slides there). Default: stays at `from`. */
  to?: number | string;
  /** Seconds (0.01…3, default 0.2). */
  duration?: number;
  /** Fade-in seconds (default 0.004). */
  attack?: number;
  /** Fade-out seconds at the end (default 60% of the duration). */
  decay?: number;
  /** Pulse width 0.05…0.95 (square and pulse). */
  duty?: number;
  /** Wobble depth in semitones, `vibratoRate` times a second. */
  vibrato?: number;
  vibratoRate?: number;
  /** Semitone steps cycled every `arpeggioRate` seconds ([0, 4, 7] is a major chord). */
  arpeggio?: number[];
  arpeggioRate?: number;
  /** Bit-crush: fewer levels (3…8) sound grittier. */
  crush?: number;
  volume?: number;
  pan?: number;
};

export function playSfx(spec: Sfx): Playing {
  return playing("soundPlay", { volume: spec.volume, pan: spec.pan, source: "sfx:" + JSON.stringify(spec) });
}

/**
 * A chiptune, as text. Each token in `notes` is one step (a 16th note at
 * `steps: 4`): a note name starts a note, "-" holds it, "." rests, and
 * "C4+E4+G4" is a chord. Drum tracks use k (kick), s (snare), h (hat),
 * o (soft hat), c (clap), t (tom). "|" and line breaks are ignored (bars).
 * Shorter tracks repeat under longer ones. Up to 90 seconds; it loops seamlessly.
 *
 *   const theme: Song = { bpm: 140, tracks: [
 *     { instrument: "pulse", notes: "E5 - G5 - | A5 - - . | G5 E5 D5 - | C5 - - - " },
 *     { instrument: "triangle", notes: "A2 - A3 - | F2 - F3 - | G2 - G3 - | C3 - C4 -" },
 *     { instrument: "drums", notes: "k . h . s . h . " },
 *   ] };
 */
export type Song = {
  /** Beats a minute (default 120). */
  bpm?: number;
  /** Steps per beat (default 4: each token is a 16th note). */
  steps?: number;
  /** 0…0.5 delays every other step (a shuffle). */
  swing?: number;
  /** false plays it once (a jingle with `playSong`). */
  loop?: boolean;
  tracks: { instrument?: Instrument; notes: string; volume?: number; octave?: number }[];
};

/**
 * Plays a song as the music while mounted, looping (null or `playing: false`:
 * silence; switching songs crossfades). It's rendered once on the phone the
 * first time (a few hundred ms for a long one), then cached.
 */
export function useSong(song: Song | null, options: { volume?: number; playing?: boolean; fade?: number } = {}): void {
  useMusic(song ? "song:" + JSON.stringify(song) : null, { fade: 0.3, ...options });
}

/** Plays a song once as a sound effect (a level-clear jingle): `playSong({ …, loop: false })`. */
export function playSong(song: Song, options: PlayOptions = {}): Playing {
  return playing("soundPlay", { ...options, source: "song:" + JSON.stringify({ ...song, loop: false }) });
}

// Callable from worklets (a game loop) too, where they play at once on the main thread.
for (const [fn, name] of [[playSound, "playSound"], [playNotes, "playNotes"], [playNote, "playNote"], [playSfx, "playSfx"]] as const) {
  (fn as unknown as { __builtin: string }).__builtin = name;
}

// MARK: Music

/**
 * One background track at a time, looping: a built-in bed ("rain", "ocean",
 * "brown"…), or an https URL (streamed, any length). Fades in and out.
 */
export const music = {
  play(source: SoundSource, options: { volume?: number; loop?: boolean; fade?: number; background?: boolean } = {}): Promise<void> {
    return nativeCall("musicPlay", { ...options, source }) as Promise<void>;
  },
  stop(options: { fade?: number } = {}): Promise<void> {
    return nativeCall("musicStop", options) as Promise<void>;
  },
  setVolume(volume: number, options: { fade?: number } = {}): Promise<void> {
    return nativeCall("musicVolume", { ...options, volume }) as Promise<void>;
  },
};

/**
 * Plays `source` as the music while mounted (null or `playing: false`: silence). Volume changes fade.
 * `background: true` goes on when the phone is locked, and with the silent switch on.
 */
export function useMusic(source: SoundSource | null, options: { volume?: number; playing?: boolean; fade?: number; background?: boolean } = {}): void {
  const { volume = 1, playing = true, fade = 1, background = false } = options;
  const on = source != null && playing;
  useEffect(() => {
    if (!on) return;
    music.play(source!, { volume, fade, background }).catch((error) => console.warn(String(error?.message ?? error)));
    return () => void music.stop({ fade: Math.min(fade, 0.5) });
    // Volume changes fade without restarting.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [on, source, background]);
  const first = useRef(true);
  useEffect(() => {
    if (first.current) { first.current = false; return; }
    if (on) void music.setVolume(volume);
  }, [volume, on]);
}

// MARK: Microphone

export type MicrophoneReading = {
  /** Loudness 0…1 (silence about 0, talking 0.5–0.7, shouting near 1). */
  level: number;
  /** The note's frequency in Hz, or 0 when there's no clear note (talking, noise). */
  pitch: number;
  /** The nearest note ("A4"), or "". */
  note: string;
  /** How far from that note: -50…50 cents (0 is in tune). */
  cents: number;
};

const silent: MicrophoneReading = { level: 0, pitch: 0, note: "", cents: 0 };

/**
 * The microphone's level and pitch as a shared value, about 20 times a
 * second (animated styles and Canvas read `mic.value` on the UI thread;
 * JS sees it about 10 times a second). Asks for the microphone the first
 * time (manifest permission "microphone"). Off while `active` is false.
 * `error` says why it couldn't start (no permission, the simulator).
 */
export function useMicrophone(options: { active?: boolean } = {}): SharedValue<MicrophoneReading> & { error: string | null } {
  const { active = true } = options;
  const reading = useSharedValue<MicrophoneReading>(silent);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    if (!active) return;
    let cancelled = false;
    (nativeCall("micStart", { id: reading.__shared }) as Promise<boolean>).then(
      () => !cancelled && setError(null),
      (e) => !cancelled && setError(String(e?.message ?? e)),
    );
    return () => {
      cancelled = true;
      void nativeCall("micStop", { id: reading.__shared });
    };
  }, [reading, active]);
  return Object.assign(reading, { error });
}

/** Starts recording from the microphone (up to 10 minutes). Needs "microphone". */
export function startRecording(): Promise<void> {
  return nativeCall("recordStart", {}).then(() => undefined);
}

/** Stops and returns the recording: `uri` is an m4a `data:` URL (play it with `playSound(uri)`, keep it in state or storage). */
export function stopRecording(): Promise<{ uri: string; duration: number }> {
  return nativeCall("recordStop", {}) as Promise<{ uri: string; duration: number }>;
}

/** Recording with state: `recording`, `seconds` so far, `start()`, `stop()` → the recording. */
export function useRecorder() {
  const [recording, setRecording] = useState(false);
  const [seconds, setSeconds] = useState(0);
  const [error, setError] = useState<string | null>(null);
  const startedAt = useRef(0);
  useEffect(() => {
    if (!recording) return;
    const timer = setInterval(() => setSeconds((Date.now() - startedAt.current) / 1000), 250);
    return () => clearInterval(timer);
  }, [recording]);
  useEffect(() => () => void (recordingNow && nativeCall("recordStop", {}).catch(() => {})), []);
  const start = useCallback(async () => {
    setError(null);
    try {
      await startRecording();
      recordingNow = true;
      startedAt.current = Date.now();
      setSeconds(0);
      setRecording(true);
    } catch (e: any) {
      setError(String(e?.message ?? e));
    }
  }, []);
  const stop = useCallback(async () => {
    setRecording(false);
    recordingNow = false;
    try {
      return await stopRecording();
    } catch (e: any) {
      setError(String(e?.message ?? e));
      return null;
    }
  }, []);
  return { recording, seconds, error, start, stop };
}
let recordingNow = false;

// MARK: Speech recognition

let nextListen = 1;

/**
 * Turns speech into text, on the phone where it can (works offline).
 * `transcript` grows as the person talks; `stop()` (or a pause) ends it.
 * Needs the "speech" permission (it uses the microphone too).
 */
export function useSpeechRecognition(options: { language?: string; onFinal?: (text: string) => void } = {}) {
  const [transcript, setTranscript] = useState("");
  const [listening, setListening] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const current = useRef(0);
  const onFinal = useRef(options.onFinal);
  onFinal.current = options.onFinal;
  useEffect(
    () =>
      listen("speechResult", (event: { id: number; text?: string; final: boolean; error?: string }) => {
        if (event.id !== current.current) return;
        if (event.error) setError(event.error);
        if (event.text != null) setTranscript(event.text);
        if (event.final) {
          setListening(false);
          if (event.text) onFinal.current?.(event.text);
        }
      }),
    [],
  );
  useEffect(() => () => void (current.current && nativeCall("listenStop", {})), []);
  const start = useCallback(async () => {
    const id = nextListen++;
    current.current = id;
    setTranscript("");
    setError(null);
    try {
      await nativeCall("listenStart", { id, language: options.language });
      setListening(true);
    } catch (e: any) {
      setError(String(e?.message ?? e));
    }
  }, [options.language]);
  const stop = useCallback(() => void nativeCall("listenStop", {}), []);
  return { transcript, listening, error, start, stop };
}
