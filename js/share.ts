// A gadget as a share target: "Send to…" from Safari, Notes or any app. It
// declares what it takes in manifest.json ("shareTarget": { "title": "Add to Todos",
// "accepts": ["text", "url"] }) and exports the handler from its main file:
//
//   export const shareTarget = defineShareTarget(({ text, url, title }) => {
//     collection("todo").add({ title: title ?? text ?? url ?? "", done: false });
//     return "Added";
//   });
//
// The phone runs it without showing the gadget, soon after the person shares
// (the next time gadg.at runs). Keep what it got in storage (useCollection).

/** What was shared: text, a link, or both, and a title when the app gave one. */
export type SharedItem = { text?: string; url?: string; title?: string };

/** The handler: gets the item; what it returns is a short note of what it did. */
export type ShareHandler = (item: SharedItem) => string | void | Promise<string | void>;

/** Types a gadget's share handler (it returns it unchanged). */
export function defineShareTarget(handler: ShareHandler): ShareHandler {
  return handler;
}
