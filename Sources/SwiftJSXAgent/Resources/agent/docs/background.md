# Background work

For something the app should do while gadg.at isn't open: fetch the latest prices, check a feed, tidy old data. Two parts:

1. Ask for it with set_manifest: `background_minutes: 60` (15 to 1440; 0 removes it).
2. Export the handler from App.tsx (or a file it re-exports):

```ts
import { defineBackground, collection } from "swiftjsx";

export const background = defineBackground(async () => {
  const res = await fetch("https://api.example.com/rates");   // its host must be in "network"
  collection("rates").put("latest", { ...(await res.json()), fetchedAt: new Date().toISOString() });
  return "Fetched rates";
});
```

- iOS decides when it runs: at most as often as asked, often hours apart, never if the person turned Background App Refresh off. Never rely on it for timing; for something at a set time use a notification or a widget timeline.
- It gets a few seconds (8 at most). Do one small job, keep the result with `collection(type)` (docs "data"), never component state. The app's widgets are drawn again right after it.
- Show when the data was fetched, so a person can tell it's fresh.
