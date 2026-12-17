// Full screen, in a host that shows the app in a frame of its own (gadg.at shows a
// gadget in a sheet under a bar with its name). A game, a video player or a camera
// asks to fill the whole screen, with no bar and no status bar:
//
//   const [fullScreen, setFullScreen] = useFullScreen();
//   <Button title={fullScreen ? "Exit Full Screen" : "Full Screen"} onPress={() => setFullScreen(!fullScreen)} />
//
// The person can always leave full screen from the host's own control, so read
// `fullScreen` rather than assuming the request stuck. Apps that are always full
// screen say so in manifest.json instead ("fullScreen": true).

import { useSyncExternalStore } from "react";
import { nativeCall } from "./renderer";

let current = false;
const listeners = new Set<() => void>();

(globalThis as any).__swiftjsx_fullScreen = (on: boolean) => {
  current = !!on;
  listeners.forEach((listener) => listener());
};

function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

/**
 * Asks the host to show the app full screen (or to leave it). Resolves to
 * whether it's full screen afterwards: a host may say no (a standalone app
 * already is the whole screen, and stays false).
 */
export async function setFullScreen(on: boolean): Promise<boolean> {
  return (await nativeCall("setFullScreen", { on: !!on })) === true;
}

/** Whether the app is full screen right now (outside of render). */
export function isFullScreen(): boolean {
  return current;
}

/**
 * `[fullScreen, setFullScreen]`: whether the host shows the app full screen,
 * re-rendering when that changes (the person can leave full screen from the
 * host's control too), and the function that asks for it.
 */
export function useFullScreen(): [boolean, (on: boolean) => Promise<boolean>] {
  return [useSyncExternalStore(subscribe, () => current), setFullScreen];
}
