// Control Center toggles: an on/off state of the gadget ("Drank water today",
// "Focus mode") in Control Center and on the Lock Screen. Declared in
// manifest.json ("toggles": [{ id, title, symbol? }]) and exported from the
// main file:
//
//   export const toggles = defineToggles({
//     water: { get: () => doneToday("water"), set: (on) => setDone("water", on) },
//   });
//
// The phone runs `get` without showing the gadget (after it closes, and after
// a toggle is flipped) and `set` when the person flips it. Keep the state in
// storage (useCollection), not in React state.

export type ToggleDefinition = {
  /** Whether it's on now. */
  get: () => boolean | Promise<boolean>;
  /** Turn it on or off. */
  set: (on: boolean) => void | Promise<void>;
};

/** Types a gadget's toggles (it returns them unchanged). Each key is a toggle id from manifest.json. */
export function defineToggles<T extends Record<string, ToggleDefinition>>(toggles: T): T {
  return toggles;
}
