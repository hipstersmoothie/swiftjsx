// Background work: a gadget that wants to do something while gadg.at isn't
// open (fetch the news, check a price, tidy its data) asks how often in
// manifest.json ("background": { "minutes": 60 }, 15 to 1440) and exports the
// handler from its main file:
//
//   export const background = defineBackground(async () => {
//     const res = await fetch("https://api.example.com/quote");
//     collection("quote").put("today", await res.json());
//     return "Got today's quote";
//   });
//
// iOS decides when the phone really wakes gadg.at (at most every 15 minutes,
// often hours apart, and not at all if the person turned Background App
// Refresh off), and gives each gadget a few seconds. Keep it short, keep
// results in storage (collection(type)), and never rely on it for timing:
// a widget timeline or a notification is the way to do something at a time.

/** The handler: what it returns is a short note of what it did (for logs). */
export type BackgroundHandler = () => string | void | Promise<string | void>;

/** Types a gadget's background handler (it returns it unchanged). */
export function defineBackground(handler: BackgroundHandler): BackgroundHandler {
  return handler;
}
