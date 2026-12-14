// Builds WidgetApp.tsx as a production app bundle (build/widget-app.js).
import { appProduction } from "../../cli/bundler.mjs";
import path from "node:path";
import { fileURLToPath } from "node:url";
const here = path.dirname(fileURLToPath(import.meta.url));
const ctx = await appProduction(path.join(here, "WidgetApp.tsx"), path.join(here, "build/widget-app.js"));
await ctx.rebuild();
await ctx.dispose();
