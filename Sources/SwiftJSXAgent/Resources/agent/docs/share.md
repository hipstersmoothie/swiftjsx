# Share target ("Send to…")

The app can take links and text that the person shares from Safari, Notes or any other app. Two parts:

1. Declare it with set_manifest: `share_target: { title: "Add to Reading List", accepts: ["url", "text"] }`.
2. Export the handler from App.tsx (or a file it re-exports):

```ts
import { defineShareTarget, collection } from "swiftjsx";

export const shareTarget = defineShareTarget(({ url, text, title }) => {
  collection("link").add({ url: url ?? "", title: title ?? text ?? url ?? "", savedAt: new Date().toISOString() });
  return "Saved";
});
```

- It runs without showing the app, soon after the person shares (the next time gadg.at runs), with the app's saved data. Keep what it got with `collection(type)` (docs "data"), never component state.
- `url` and `text` come only if the manifest accepts them; `title` is the page's title when the sharing app gives one. Any of them can be missing.
