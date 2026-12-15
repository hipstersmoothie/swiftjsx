// Live Activities: something going on right now (a timer, a delivery, a
// game's score) on the Lock Screen and in the Dynamic Island. A gadget
// declares them in manifest.json ("liveActivities": [{ id, title }]) and
// exports how each one looks from its main file:
//
//   export const liveActivities = defineLiveActivities({
//     timer: {
//       render: ({ label, endsAt }) => <HStack>…<Text date={endsAt} dateStyle="timer" /></HStack>,
//       compactTrailing: ({ endsAt }) => <Text date={endsAt} dateStyle="timer" />,
//     },
//   });
//
//   const id = await startLiveActivity("timer", { label: "Pasta", endsAt: Date.now() + 9 * 60_000 });
//   await updateLiveActivity(id, { … });   // draws it again with new props
//   await endLiveActivity(id);
//
// The phone draws an activity ahead of time from its props (like a widget):
// no state, effects or animations, and nothing ticks unless it's a
// `<Text date={…} dateStyle="timer" />`, which counts on its own. Keep props
// small (they're JSON) and the drawing simple: it has to fit in 4 KB.
import type { ReactNode } from "react";
import { host, hostAsync } from "./data";

/** Where an activity is drawn. */
export type LiveActivityPlace = "lockScreen" | "compactLeading" | "compactTrailing" | "minimal";

export type LiveActivityDefinition<P = any> = {
  /** The Lock Screen banner (also the bottom of the expanded Dynamic Island). */
  render: (props: P & { place: LiveActivityPlace }) => ReactNode;
  /** The Dynamic Island's left half (default: the gadget's icon). */
  compactLeading?: (props: P & { place: LiveActivityPlace }) => ReactNode;
  /** The Dynamic Island's right half (keep it to a few characters). */
  compactTrailing?: (props: P & { place: LiveActivityPlace }) => ReactNode;
  /** The small circle when two activities share the Dynamic Island (default: the icon). */
  minimal?: (props: P & { place: LiveActivityPlace }) => ReactNode;
};

/** Types a gadget's Live Activities (it returns them unchanged). Each key is an id from manifest.json. */
export function defineLiveActivities<T extends Record<string, LiveActivityDefinition<any>>>(activities: T): T {
  return activities;
}

/** A Live Activity of this gadget that's running. */
export type RunningLiveActivity = { id: string; activity: string; props: any };

/**
 * Starts a Live Activity declared in manifest.json with `props`; resolves to
 * its id. Fails when the person turned Live Activities off for gadg.at, or
 * the drawing is too big.
 */
export function startLiveActivity<P extends object>(activity: string, props: P): Promise<string> {
  return hostAsync("activity.start", { activity, props });
}

/** Draws a running activity again with new props. */
export function updateLiveActivity<P extends object>(id: string, props: P): Promise<void> {
  return hostAsync("activity.update", { id, props });
}

/**
 * Ends an activity. With `props`, it shows them one last time; it stays on
 * the Lock Screen a while unless `dismiss: "now"`.
 */
export function endLiveActivity<P extends object>(id: string, options?: { props?: P; dismiss?: "now" | "default" }): Promise<void> {
  return hostAsync("activity.end", { id, props: options?.props, dismiss: options?.dismiss ?? "default" });
}

/** This gadget's running activities. */
export function runningLiveActivities(): RunningLiveActivity[] {
  return host("activity.list", {});
}
