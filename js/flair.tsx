// Motion polish for ordinary UI: particles over views, `celebrate()`, and
// Lottie animations. (Hero transitions are the `matchedId` prop; animated
// text is `textEffect`.)

import { useSyncExternalStore, type FC, type ReactNode } from "react";
import type { ColorValue, Modifiers } from "./components";
import { addRootElement } from "./renderer";
import { Portal } from "./components";

const host = <P,>(tag: string) => tag as unknown as FC<P>;

export type ParticlePreset =
  | "confetti" | "sparkles" | "fireworks" | "hearts" | "snow" | "rain" | "bubbles" | "fire" | "smoke" | "explosion";

/**
 * A see-through layer of particles over (or behind) other views; touches pass
 * through. Put it in a ZStack or `overlay`. `emoji` uses an emoji as the
 * particle ("🎉", "🌸", "⭐️"). `origin` "top" | "center" | "bottom" or [x, y]
 * from 0 to 1. Continuous, or `burst={n}` fires n each time the number changes
 * (`count` each time when given: `burst={wins} count={80}`).
 */
export const ParticleView = host<
  Modifiers & {
    preset?: ParticlePreset;
    emoji?: string;
    color?: ColorValue;
    colors?: ColorValue[];
    origin?: "top" | "center" | "bottom" | [number, number];
    burst?: number;
    /** Particles per burst; `burst` is then just a counter. */
    count?: number;
    emitting?: boolean;
    birthRate?: number;
    /** Emoji size in points (28). */
    size?: number;
    speed?: number;
  }
>("ParticleView");

let shown: { id: number; preset: ParticlePreset; emoji?: string } | null = null;
const listeners = new Set<() => void>();
let nextCelebration = 1;

/**
 * A full-screen burst over everything: `celebrate()` (confetti),
 * `celebrate("fireworks")`, `celebrate("hearts")`, `celebrate("confetti", { emoji: "🎉" })`.
 * For wins, streaks and finished tasks. Clears itself.
 */
export function celebrate(preset: ParticlePreset = "confetti", options: { emoji?: string } = {}): void {
  const id = nextCelebration++;
  shown = { id, preset, emoji: options.emoji };
  listeners.forEach((l) => l());
  setTimeout(() => {
    if (shown?.id === id) {
      shown = null;
      listeners.forEach((l) => l());
    }
  }, 5000);
}

function CelebrationHost(): ReactNode {
  const current = useSyncExternalStore(
    (listener) => {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
    () => shown,
  );
  if (!current) return null;
  const burst = current.preset === "confetti" ? 160 : current.preset === "fireworks" ? 90 : 40;
  return (
    <Portal alignment="center" interactive={false}>
      <ParticleView key={current.id} preset={current.preset} emoji={current.emoji} burst={burst} frame={{ maxWidth: "infinity", maxHeight: "infinity" }} ignoresSafeArea />
    </Portal>
  );
}

addRootElement("swiftjsx-celebrations", <CelebrationHost />);

/**
 * A Lottie animation from an https URL to its .json (the host must be in the
 * manifest's "network"). Loops by default; `loop={false}` plays once
 * (`onFinish`), `playing={false}` pauses, `progress` 0…1 scrubs it (drive
 * it from state or a slider), `speed` 2 is twice as fast. Give it a size.
 */
export const Lottie = host<
  Modifiers & {
    src: string;
    loop?: boolean;
    playing?: boolean;
    progress?: number;
    speed?: number;
    onFinish?: () => void;
    onError?: (message: string) => void;
  }
>("Lottie");
