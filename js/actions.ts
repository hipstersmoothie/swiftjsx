// Actions for Shortcuts and Siri. A gadget declares them in manifest.json
// ("actions": [{ id, title, input?: { title, type: "text" | "number" } }]) and
// exports them from its main file:
//
//   export const actions = defineActions({
//     add: (title: string) => { addTodo(title); return `Added “${title}”`; },
//     today: () => `${dueToday().length} due today`,
//   });
//
// The phone runs an action in the gadget (with its storage), without showing
// it, when a shortcut or Siri asks; what it returns is what they show or say.
// Save changes to storage (a persisted store, localStorage) before returning.

/** An action: gets the input (a string or number, when the manifest declares one) and returns what to tell the person. */
export type ActionFunction = (input: any) => string | number | void | Promise<string | number | void>;

/** Types a gadget's actions (it returns them unchanged). Each key is an action id from manifest.json. */
export function defineActions<T extends Record<string, ActionFunction>>(actions: T): T {
  return actions;
}
