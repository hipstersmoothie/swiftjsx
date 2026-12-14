// Bundles the spike's compilers for JavaScriptCore (build/compiler.js,
// build/sucrase.js) and the example apps' sources as JSON (build/apps.json).
import * as esbuild from "esbuild";
import { readdir, readFile, writeFile, mkdir } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const shim = (name) => path.join(here, "shims", name);
const common = {
  bundle: true,
  format: "iife",
  platform: "browser",
  target: "es2022",
  minify: !process.env.NOMINIFY,
  legalComments: "none",
  logLevel: "warning",
  define: { "process.env.NODE_ENV": '"production"', "process.env.BABEL_ENV": "undefined", "process.env.BABEL_TYPES_8_BREAKING": "undefined" },
  alias: {
    path: shim("path.js"), "node:path": shim("path.js"),
    fs: shim("empty.cjs"), "node:fs": shim("empty.cjs"),
    os: shim("os.js"), tty: shim("tty.js"), util: shim("util.js"),
    crypto: shim("crypto.js"), buffer: shim("buffer.js"), assert: shim("assert.cjs"), module: shim("empty.cjs"), url: shim("empty.cjs"),
    v8: shim("empty.cjs"), worker_threads: shim("empty.cjs"), child_process: shim("empty.cjs"), process: shim("empty.cjs"),
    esbuild: shim("esbuild.js"),
  },
  // Resolve Babel from this folder for the shared plugins in ../../cli too.
  nodePaths: [path.join(here, "node_modules")],
  banner: { js: "var global = globalThis; var process = globalThis.process || { env: {}, cwd: function () { return '/'; }, platform: 'ios', version: 'v20.0.0', versions: {}, emitWarning: function () {}, stdout: { fd: 1, isTTY: false }, stderr: { fd: 2, isTTY: false }, nextTick: function (f) { Promise.resolve().then(f); } }; globalThis.process = process;" },
};
await mkdir(path.join(here, "build"), { recursive: true });
const results = await Promise.all([
  esbuild.build({ ...common, entryPoints: [path.join(here, "compiler.mjs")], globalName: "SwiftJSXCompiler", outfile: path.join(here, "build/compiler.js"), metafile: true }),
  esbuild.build({ ...common, entryPoints: [path.join(here, "sucrase.mjs")], globalName: "SucraseCompiler", outfile: path.join(here, "build/sucrase.js"), metafile: true }),
]);
for (const r of results) for (const [file, out] of Object.entries(r.metafile.outputs)) console.log(`${path.basename(file)}: ${(out.bytes / 1024).toFixed(0)} KB`);

const apps = {};
const root = path.join(here, "../../miniapps");
for (const name of ["hacker-news", "calculator", "game2048", "recipes"]) {
  const files = {};
  for (const file of (await readdir(path.join(root, name, "source"))).filter((f) => /\.tsx?$/.test(f)).sort()) {
    files[`${name}/${file}`] = await readFile(path.join(root, name, "source", file), "utf8");
  }
  // Example apps export their root component (the gallery mounts them): render it.
  files[`${name}/main.tsx`] = `import * as app from "./App";\nimport { render } from "swiftjsx";\nconst Root = Object.values(app).find((v) => typeof v === "function") as () => JSX.Element;\nrender(<Root />);\n`;
  apps[name] = { entry: `${name}/main.tsx`, files };
}
await writeFile(path.join(here, "build/apps.json"), JSON.stringify(apps));
console.log(`apps.json: ${Object.keys(apps).join(", ")}`);
