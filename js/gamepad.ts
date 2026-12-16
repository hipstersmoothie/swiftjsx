// Game input: one shared value a game reads every frame, fed by the on-screen
// <VirtualPad>, a hardware keyboard (arrows / WASD, space, X, return) and game
// controllers.
//
//   const pad = useGamepad({ onPress: (b) => b === "start" && setPaused(!paused) });
//   useFrameCallback(({ dt }) => { player.value.x += pad.value.x * 120 * dt; if (pad.value.a) jump(); });
//   <ZStack>
//     <Canvas … />
//     <VirtualPad layout="dpad" buttons={["a", "b"]} />
//   </ZStack>

import { useEffect, useRef, type FC } from "react";
import type { ColorValue, Modifiers } from "./components";
import { nativeCall } from "./renderer";
import { listen } from "./services";
import { useSharedValue, type SharedValue } from "./worklets";

export type GamepadButton = "a" | "b" | "start";

/** Where the controls are now. Sticks are -1…1, with y going down (like the screen). */
export type Gamepad = {
  /** The d-pad, joystick, arrow keys or left stick. */
  x: number;
  y: number;
  /** The aiming stick (`layout="twinstick"` or a controller's right stick), while `aiming`. */
  aimX: number;
  aimY: number;
  aiming: boolean;
  /** A: jump / fire (space, Z). B: the second action (X, shift). start: pause (return, P). */
  a: boolean;
  b: boolean;
  start: boolean;
  /** What was used last: "touch", "keyboard", "controller" (hide the on-screen pad for the last two). */
  source: "touch" | "keyboard" | "controller" | null;
};

const idle: Gamepad = { x: 0, y: 0, aimX: 0, aimY: 0, aiming: false, a: false, b: false, start: false, source: null };

/**
 * The game controls as a shared value, written on the main thread the moment
 * they change: read `pad.value` in a `useFrameCallback` loop, a `<Canvas>`
 * `update`, or an animated style. The JS thread sees it about 10 times a second
 * (button changes at once); `onPress` runs on the JS thread when a button goes down
 * (menus, pause, "press A to start").
 */
export function useGamepad(options: { onPress?: (button: GamepadButton) => void } = {}): SharedValue<Gamepad> {
  const pad = useSharedValue<Gamepad>(idle);
  const onPress = useRef(options.onPress);
  onPress.current = options.onPress;
  useEffect(() => {
    void nativeCall("gamepadStart", { id: pad.__shared });
    const off = listen("gamepad:press", (button) => onPress.current?.(button as GamepadButton));
    return () => {
      off();
      void nativeCall("gamepadStop", { id: pad.__shared });
    };
  }, [pad]);
  return pad;
}

const host = <P,>(tag: string) => tag as unknown as FC<P>;

/**
 * On-screen game controls that feed `useGamepad()`. Put it over the game in a
 * ZStack: it fills the space and only the controls catch touches.
 *
 * - `layout`: "dpad" (default; 8 directions) or "joystick" (a stick that
 *   appears under the thumb) with `buttons` on the right; "twinstick"
 *   (move and aim sticks); "buttons" (only buttons).
 * - `buttons`: which, right to left ("a", "b", "start"); default ["a", "b"]. `labels` renames them ({ a: "JUMP" }).
 * - `look`: "glass" (default), "pixel" (chunky and flat, for 8-bit games), "neon" (glowing outlines).
 * - `color`, `accent` (pressed, and the A button), `size` (points, default 128), `opacity`.
 */
export const VirtualPad = host<
  Modifiers & {
    layout?: "dpad" | "joystick" | "twinstick" | "buttons";
    buttons?: GamepadButton[];
    labels?: Partial<Record<GamepadButton, string>>;
    look?: "glass" | "pixel" | "neon";
    color?: ColorValue;
    accent?: ColorValue;
    size?: number;
    opacity?: number;
  }
>("VirtualPad");
