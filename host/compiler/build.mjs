// esbuild options that bundle compiler.mjs for JavaScriptCore (no Node):
// Node built-ins Babel touches are replaced by the small shims next to this
// file, and the worklets plugin's esbuild call by Babel's TypeScript transform.
// Used by scripts/build.mjs.
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const shim = (name) => path.join(here, "shims", name);

export const compilerBuild = {
  entryPoints: [path.join(here, "compiler.mjs")],
  globalName: "SwiftJSXCompiler",
  bundle: true,
  format: "iife",
  platform: "browser",
  target: "es2022",
  minify: true,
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
  banner: { js: "var global = globalThis; var process = globalThis.process || { env: {}, cwd: function () { return '/'; }, platform: 'ios', version: 'v20.0.0', versions: {}, emitWarning: function () {}, stdout: { fd: 1, isTTY: false }, stderr: { fd: 2, isTTY: false }, nextTick: function (f) { Promise.resolve().then(f); } }; globalThis.process = process;" },
};
