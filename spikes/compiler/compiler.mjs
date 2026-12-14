// The on-phone compiler, as a spike: the same Babel passes `cli/bundler.mjs`
// runs per file, plus the TypeScript, JSX and ES-module transforms esbuild
// does today, then a tiny linker instead of esbuild's bundler. Bundled for
// JavaScriptCore as `globalThis.SwiftJSXCompiler` (build.mjs).

import { transformSync } from "@babel/core";
import reactCompiler from "babel-plugin-react-compiler";
import refresh from "react-refresh/babel";
import typescript from "@babel/plugin-transform-typescript";
import jsxDevelopment from "@babel/plugin-transform-react-jsx-development";
import jsxProduction from "@babel/plugin-transform-react-jsx";
import commonjs from "@babel/plugin-transform-modules-commonjs";
import workletsPlugin, { markAutoWorklets } from "../../cli/worklets-plugin.mjs";

const WORKLET_HINT = /worklet|useAnimatedStyle|useDerivedValue|useAnimatedReaction|<Canvas/;
const now = () => (typeof performance !== "undefined" ? performance.now() : Date.now());

/**
 * One file: TSX in, a CommonJS module body out (for `link`).
 * Options: `dev` (React Refresh + dev JSX, default true), `compiler` (the
 * React Compiler, default true). Returns { code, skipped, timings }.
 */
export function compileFile(source, filename, { dev = true, compiler = true } = {}) {
  const timings = {};
  const tsx = !/\.(ts|mts|cts)$/.test(filename);
  const options = {
    filename,
    babelrc: false,
    configFile: false,
    sourceType: "module",
    parserOpts: { plugins: tsx ? ["jsx", "typescript"] : ["typescript"] },
  };
  const pass = (name, code, plugins) => {
    const start = now();
    const result = transformSync(code, { ...options, plugins });
    timings[name] = (timings[name] ?? 0) + now() - start;
    return result.code;
  };
  const skipped = [];
  const hasWorklets = WORKLET_HINT.test(source);
  let code = source;
  if (hasWorklets) code = pass("markWorklets", code, [markAutoWorklets]);
  if (compiler) {
    code = pass("reactCompiler", code, [[reactCompiler, {
      target: "19",
      panicThreshold: "none",
      // It looks for react-native-reanimated with require.resolve.
      enableReanimatedCheck: false,
      environment: dev ? { enableResetCacheOnSourceFileChanges: true } : {},
      logger: {
        logEvent(_file, event) {
          if (event.kind !== "CompileError" && event.kind !== "PipelineError") return;
          const detail = event.detail ?? {};
          skipped.push({ line: event.fnLoc?.start.line ?? null, reason: String(detail.reason ?? detail.options?.reason ?? event.data ?? "unknown") });
        },
      },
    }]]);
  }
  if (hasWorklets) code = pass("worklets", code, [workletsPlugin]);
  // Refresh registration, then TypeScript, JSX and import/export, in one pass
  // over the compiler's printed output (refresh needs the printed source; see
  // cli/bundler.mjs).
  code = pass("final", code, [
    ...(dev ? [[refresh, { skipEnvCheck: true }]] : []),
    [typescript, { isTSX: tsx, allExtensions: true, onlyRemoveTypeImports: false }],
    [dev ? jsxDevelopment : jsxProduction, { runtime: "automatic" }],
    [commonjs, { importInterop: "babel" }],
  ]);
  return { code, skipped, timings };
}

/**
 * Links compiled modules into one app bundle, like esbuild's IIFE output:
 * each module is a function; relative imports resolve within `modules`, and
 * bare ones (react, swiftjsx, the preinstalled libraries) to the runtime's
 * copies in `globalThis.__swiftjsx_modules`.
 */
export function link(modules, entry, { refreshIds = true } = {}) {
  let out = "(function () {\nvar __defs = {\n";
  for (const [path, code] of Object.entries(modules)) {
    const id = JSON.stringify(path);
    const prelude = refreshIds
      ? `var $RefreshReg$ = (type, name) => __swiftjsx_refresh.register(type, ${id} + " " + name);\nvar $RefreshSig$ = __swiftjsx_refresh.signature;\n`
      : "";
    out += `${id}: function (module, exports, require) {\n${prelude}${code}\n},\n`;
  }
  out += `};\n${LOADER}\n__load(${JSON.stringify(entry)});\n})();\n`;
  return out;
}

const LOADER = `
var __cache = {};
function __resolve(from, request) {
  if (request[0] !== ".") return null;
  var parts = from.split("/").slice(0, -1);
  request.split("/").forEach(function (p) { if (p === "..") parts.pop(); else if (p !== ".") parts.push(p); });
  var base = parts.join("/");
  var tries = [base, base + ".tsx", base + ".ts", base + ".jsx", base + ".js", base + "/index.tsx", base + "/index.ts", base + "/index.js"];
  for (var i = 0; i < tries.length; i++) if (__defs[tries[i]]) return tries[i];
  throw new Error("Cannot find module '" + request + "' from " + from);
}
function __load(path) {
  if (__cache[path]) return __cache[path].exports;
  var module = (__cache[path] = { exports: {} });
  __defs[path](module, module.exports, function (request) {
    var resolved = __resolve(path, request);
    if (resolved) return __load(resolved);
    var shared = globalThis.__swiftjsx_modules && globalThis.__swiftjsx_modules[request];
    if (!shared) throw new Error("The module '" + request + "' isn't available (imported from " + path + ")");
    return shared;
  });
  return module.exports;
}`;

/** Compiles every file of an app and links it. Returns { bundle, files: { path: { skipped, timings } } }. */
export function compileApp(files, entry, options = {}) {
  const compiled = {}, report = {};
  for (const [path, source] of Object.entries(files)) {
    const result = compileFile(source, path, options);
    compiled[path] = result.code;
    report[path] = { skipped: result.skipped, timings: result.timings };
  }
  return { bundle: link(compiled, entry, { refreshIds: options.dev !== false }), files: report };
}
