// Collects what the type checker sees on the phone into build/fs.json (a
// virtual file system: path → text), and copies TypeScript's typescript.js.
//
//   /lib/          ES2023 + Intl libs, no DOM (the web APIs SwiftJSX has are in its .d.ts)
//   /node_modules/ swiftjsx (dist/types, native SDK types stubbed: guests don't get them),
//                  @types/react + csstype, and the preinstalled libraries' types
//   /app/<name>/   example apps to check
import { readdir, readFile, writeFile, mkdir, copyFile, stat } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.join(here, "../..");
const fs = {};

// Libs: the closure of lib.es2023 and lib.es2023.intl over `/// <reference lib>`.
const tsLib = path.join(here, "node_modules/typescript/lib");
const pending = ["es2023", "es2023.intl"];
const seen = new Set();
while (pending.length) {
  const name = pending.pop();
  if (seen.has(name)) continue;
  seen.add(name);
  const text = await readFile(path.join(tsLib, `lib.${name}.d.ts`), "utf8");
  fs[`/lib/lib.${name}.d.ts`] = text;
  for (const m of text.matchAll(/\/\/\/\s*<reference lib="([^"]+)"/g)) pending.push(m[1].toLowerCase());
}

async function walk(dir, out = []) {
  for (const entry of await readdir(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) await walk(full, out);
    else out.push(full);
  }
  return out;
}

// A package's declarations and package.json, under /node_modules/<name>.
async function addPackage(name, from = path.join(root, "node_modules", name)) {
  for (const file of await walk(from)) {
    const rel = path.relative(from, file);
    if (rel.split(path.sep).includes("node_modules")) continue;
    if (rel === "package.json" || /\.d\.[mc]?ts$/.test(rel)) fs[`/node_modules/${name}/${rel}`] = await readFile(file, "utf8");
  }
}

// SwiftJSX as the package apps import.
for (const file of await walk(path.join(root, "dist/types"))) {
  const rel = path.relative(path.join(root, "dist/types"), file);
  fs[`/node_modules/swiftjsx/${rel}`] = rel === "native-namespace.d.ts"
    ? "// Guests don't get the native backend.\nexport interface NativeNamespace { [name: string]: any }\n"
    : await readFile(file, "utf8");
}
fs["/node_modules/swiftjsx/package.json"] = JSON.stringify({ name: "swiftjsx", types: "index.d.ts" });

for (const name of ["@types/react", "csstype", "zustand", "@tanstack/react-query", "@tanstack/query-core", "date-fns", "zod", "immer", "nanoid", "jotai"]) {
  await addPackage(name);
}

for (const app of ["hacker-news", "calculator", "recipes"]) {
  const dir = path.join(root, "miniapps", app, "source");
  for (const file of (await readdir(dir)).filter((f) => /\.tsx?$/.test(f))) {
    fs[`/app/${app}/${file}`] = await readFile(path.join(dir, file), "utf8");
  }
}

await mkdir(path.join(here, "build"), { recursive: true });
await writeFile(path.join(here, "build/fs.json"), JSON.stringify(fs));
await copyFile(path.join(tsLib, "typescript.js"), path.join(here, "build/typescript.js"));
const groups = {};
for (const [p, text] of Object.entries(fs)) {
  const key = p.startsWith("/node_modules/") ? p.split("/").slice(2, p.split("/")[2].startsWith("@") ? 4 : 3).join("/") : p.split("/")[1];
  groups[key] = (groups[key] ?? 0) + text.length;
}
for (const [k, v] of Object.entries(groups)) console.log(`${k}: ${(v / 1024).toFixed(0)} KB`);
console.log(`fs.json: ${Object.keys(fs).length} files, ${((await stat(path.join(here, "build/fs.json"))).size / 1048576).toFixed(1)} MB; typescript.js ${((await stat(path.join(here, "build/typescript.js"))).size / 1048576).toFixed(1)} MB`);
