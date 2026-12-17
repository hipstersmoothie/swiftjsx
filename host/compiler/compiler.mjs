// The on-phone compiler: turns an app's TypeScript/TSX files into one bundle
// that JSXRuntime runs, inside JavaScriptCore with no Node and no esbuild.
//
// Per file, the same Babel passes cli/bundler.mjs runs (worklet marking, the
// React Compiler, worklets, React Refresh), plus the TypeScript, JSX and
// ES-module transforms esbuild does on a Mac; then a tiny linker instead of
// esbuild's bundler. Built by scripts/build.mjs into
// Sources/SwiftJSXCompiler/Resources/compiler.js as `globalThis.SwiftJSXCompiler`;
// Sources/SwiftJSXCompiler/GuestCompiler.swift drives it.
//
// Everything reports problems as diagnostics rather than throwing:
//   { severity: "error" | "warning", kind: "syntax" | "import" | "reactCompiler",
//     file, line, column (1-based), message, frame? }

import { transformSync } from "@babel/core";
import reactCompiler from "babel-plugin-react-compiler";
import refresh from "react-refresh/babel";
import typescript from "@babel/plugin-transform-typescript";
import jsxDevelopment from "@babel/plugin-transform-react-jsx-development";
import jsxProduction from "@babel/plugin-transform-react-jsx";
import commonjs from "@babel/plugin-transform-modules-commonjs";
import workletsPlugin, { markAutoWorklets } from "../../cli/worklets-plugin.mjs";
import { moduleTypeProvider } from "../../cli/compiler-types.mjs";
import { LIBRARIES } from "../../cli/libraries.mjs";

/** What apps can import besides their own files (js/runtime-entry.ts). */
export const SHARED_MODULES = ["react", "react/jsx-runtime", "react/jsx-dev-runtime", "react/compiler-runtime", "swiftjsx", ...LIBRARIES];

// Keep in sync with JSXRuntime.productionBanner.
const PRODUCTION_BANNER = "/* swiftjsx:production */";
const WORKLET_HINT = /worklet|useAnimatedStyle|useDerivedValue|useAnimatedReaction|useFrameCallback|<Canvas/;
const SOURCE = /\.(tsx|ts|jsx|js|mts|mjs)$/;
const now = () => (typeof performance !== "undefined" ? performance.now() : Date.now());

/**
 * One file: TS/TSX in, a CommonJS module body out (for `link`).
 * Options: `dev` (React Refresh + dev JSX, default true), `compiler` (the
 * React Compiler, default true).
 * Returns { code, map, imports: [{ request, line, column }], diagnostics, timings };
 * `code` is null when the file doesn't parse.
 */
export function compileFile(source, filename, { dev = true, compiler = true } = {}) {
  const timings = {};
  const diagnostics = [];
  const imports = [];
  const tsx = !/\.(ts|mts|cts)$/.test(filename);
  const options = {
    filename,
    // Paths in messages and source maps stay relative to the app's folder.
    cwd: "/",
    sourceFileName: filename,
    babelrc: false,
    configFile: false,
    sourceType: "module",
    sourceMaps: true,
    parserOpts: { plugins: tsx ? ["jsx", "typescript"] : ["typescript"] },
  };
  let code = source;
  let map = null;
  let first = true;
  const pass = (name, plugins) => {
    const start = now();
    // The first pass sees the original source: record imports there, with
    // their real positions.
    const all = first ? [collectImports(imports), ...plugins] : plugins;
    first = false;
    const result = transformSync(code, { ...options, inputSourceMap: map ?? undefined, plugins: all });
    timings[name] = (timings[name] ?? 0) + now() - start;
    code = result.code;
    map = result.map;
  };
  try {
    const hasWorklets = WORKLET_HINT.test(source);
    if (hasWorklets) pass("markWorklets", [markAutoWorklets]);
    if (compiler) pass("reactCompiler", [[reactCompiler, reactCompilerOptions(filename, source, dev, diagnostics)]]);
    if (hasWorklets) pass("worklets", [workletsPlugin]);
    // Refresh registration, then TypeScript, JSX and import/export, in one pass
    // over the compiler's printed output (Refresh reads hook calls from the
    // printed source; see cli/bundler.mjs).
    pass("final", [
      ...(dev ? [[refresh, { skipEnvCheck: true }]] : []),
      [typescript, { isTSX: tsx, allExtensions: true, onlyRemoveTypeImports: false }],
      [dev ? jsxDevelopment : jsxProduction, { runtime: "automatic" }],
      [commonjs, { importInterop: "babel" }],
    ]);
  } catch (error) {
    diagnostics.push(syntaxError(error, filename, source));
    return { code: null, map: null, imports, diagnostics, timings };
  }
  return { code, map, imports, diagnostics, timings };
}

/**
 * Babel plugin: records every runtime import (not `import type`) with its
 * position. It scans when the pass starts, before the pass's other plugins
 * add imports of their own (the React Compiler's memo cache).
 */
function collectImports(imports) {
  const add = (literal) => imports.push({ request: literal.value, line: literal.loc.start.line, column: literal.loc.start.column + 1 });
  return () => ({
    name: "swiftjsx-collect-imports",
    visitor: {
      Program(program) {
        program.traverse({
          "ImportDeclaration|ExportNamedDeclaration|ExportAllDeclaration"(path) {
            const { node } = path;
            if (!node.source || node.importKind === "type" || node.exportKind === "type") return;
            if (node.specifiers?.length && node.specifiers.every((s) => s.importKind === "type" || s.exportKind === "type")) return;
            add(node.source);
          },
          CallExpression(path) {
            const { node } = path;
            const isRequire = node.callee.type === "Identifier" && node.callee.name === "require" && !path.scope.hasBinding("require");
            if ((isRequire || node.callee.type === "Import") && node.arguments[0]?.type === "StringLiteral") add(node.arguments[0]);
          },
        });
      },
    },
  });
}

function reactCompilerOptions(filename, source, dev, diagnostics) {
  return {
    target: "19",
    // Skip (and report) components the compiler can't prove safe; never fail the build.
    panicThreshold: "none",
    // It looks for react-native-reanimated with require.resolve.
    enableReanimatedCheck: false,
    // Drop a component's memo cache when its source changes (see cli/bundler.mjs).
    // Shared values are mutable boxes (cli/compiler-types.mjs).
    environment: { moduleTypeProvider, ...(dev ? { enableResetCacheOnSourceFileChanges: true } : {}) },
    logger: {
      logEvent(_file, event) {
        if (event.kind !== "CompileError" && event.kind !== "PipelineError") return;
        const detail = event.detail ?? {};
        const loc = detail.loc ?? detail.primaryLocation?.() ?? detail.options?.loc ?? event.fnLoc;
        const reason = detail.reason ?? detail.options?.reason ?? event.data ?? "unknown reason";
        const description = detail.description ?? detail.options?.description;
        const line = loc?.start?.line ?? event.fnLoc?.start.line ?? 1;
        const column = (loc?.start?.column ?? 0) + 1;
        diagnostics.push({
          severity: "warning",
          kind: "reactCompiler",
          file: filename,
          line,
          column,
          message: `React Compiler skipped this ${event.fnName ? `function (${event.fnName})` : "function"}, so it isn't memoized: ${reason}${description ? `. ${description}` : ""}`,
          frame: codeFrame(source, line, column),
        });
      },
    },
  };
}

function syntaxError(error, filename, source) {
  const line = error.loc?.line ?? 1;
  const column = (error.loc?.column ?? 0) + 1;
  // Babel's message is "<file>: <reason> (line:col)" followed by its own frame.
  let message = String(error.message ?? error).split("\n")[0];
  message = message.replace(`/${filename}: `, "").replace(`${filename}: `, "").replace(/ \(\d+:\d+\)$/, "");
  return { severity: "error", kind: "syntax", file: filename, line, column, message, frame: codeFrame(source, line, column) };
}

/** A few lines around `line` with a caret under `column` (both 1-based). */
export function codeFrame(source, line, column) {
  const lines = source.split("\n");
  const from = Math.max(1, line - 2), to = Math.min(lines.length, line + 2);
  const width = String(to).length;
  const out = [];
  for (let n = from; n <= to; n++) {
    out.push(`${n === line ? ">" : " "} ${String(n).padStart(width)} | ${lines[n - 1] ?? ""}`);
    if (n === line) out.push(`  ${" ".repeat(width)} | ${" ".repeat(Math.max(0, column - 1))}^`);
  }
  return out.join("\n");
}

/** The file a relative import names, from the app's files (same rules as the bundle's loader). */
export function resolveImport(from, request, has) {
  if (request[0] !== ".") return null;
  const parts = from.split("/").slice(0, -1);
  for (const p of request.split("/")) {
    if (p === "..") parts.pop();
    else if (p !== ".") parts.push(p);
  }
  const base = parts.join("/");
  for (const candidate of [base, `${base}.tsx`, `${base}.ts`, `${base}.jsx`, `${base}.js`, `${base}/index.tsx`, `${base}/index.ts`, `${base}/index.js`]) {
    if (has(candidate)) return candidate;
  }
  return null;
}

/** Diagnostics for imports that won't resolve at runtime. */
function checkImports(file, imports, has, source) {
  const out = [];
  for (const { request, line, column } of imports) {
    let message = null;
    if (request[0] === ".") {
      if (!resolveImport(file, request, has)) message = `Can't find "${request}" (imported from ${file})`;
    } else if (!SHARED_MODULES.includes(request)) {
      const library = SHARED_MODULES.find((m) => request.startsWith(`${m}/`));
      message = library
        ? `Import from "${library}" instead of "${request}"`
        : `The module "${request}" isn't available. Apps can import react, swiftjsx and the preinstalled libraries: ${LIBRARIES.join(", ")}`;
    }
    if (message) out.push({ severity: "error", kind: "import", file, line, column, message, frame: codeFrame(source, line, column) });
  }
  return out;
}

/**
 * Links compiled modules into one app bundle, like esbuild's IIFE output:
 * each module is a function; relative imports resolve within `modules`, and
 * bare ones (react, swiftjsx, the preinstalled libraries) to the runtime's
 * copies through `__swiftjsx_require`.
 *
 * Development bundles keep their modules in `globalThis.__swiftjsx_app`, so a
 * hot update (the same bundle with some modules changed, run in the same
 * context) re-runs only the changed modules, in place: the same `exports`
 * object, so importers see the new code, and module-level state elsewhere
 * (stores, caches) survives. Like Metro, a module that exports only
 * components takes the update itself; otherwise its importers re-run too.
 *
 * Returns { bundle, modules: [{ file, line }] }: the bundle line (1-based)
 * each module's compiled code starts on, for mapping runtime errors back.
 */
export function link(modules, entry, { dev = true } = {}) {
  const chunks = [];
  const placed = [];
  let line = 1;
  const push = (text) => {
    chunks.push(text);
    line += text.split("\n").length;
  };
  if (!dev) push(PRODUCTION_BANNER);
  push("(function () {\nvar __defs = {}, __versions = {};");
  for (const [file, code] of Object.entries(modules)) {
    const id = JSON.stringify(file);
    push(`__versions[${id}] = ${JSON.stringify(hash(code))};\n__defs[${id}] = function (module, exports, require) {`);
    if (dev) push(`var $RefreshReg$ = function (type, name) { __swiftjsx_refresh.register(type, ${id} + " " + name); };\nvar $RefreshSig$ = __swiftjsx_refresh.signature;`);
    placed.push({ file, line });
    // Babel defines re-exports (`export { x } from`, `export *`) as getters,
    // non-configurable: a hot update re-runs the module on the same exports
    // object, and defining them again would throw. In development they're
    // configurable.
    push(`${dev ? code.replaceAll("Object.defineProperty(exports, ", "__defineExport(exports, ") : code}\n};`);
  }
  push(`${dev ? DEV_LOADER : LOADER}\n__start(${JSON.stringify(entry)});\n})();`);
  return { bundle: chunks.join("\n"), modules: placed };
}

/** 32-bit FNV-1a, as hex: tells a hot update which modules changed. */
function hash(text) {
  let h = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) h = Math.imul(h ^ text.charCodeAt(i), 0x01000193) >>> 0;
  return h.toString(16);
}

const RESOLVE = `function __resolve(defs, from, request) {
  var parts = from.split("/").slice(0, -1);
  request.split("/").forEach(function (p) { if (p === "..") parts.pop(); else if (p !== ".") parts.push(p); });
  var base = parts.join("/");
  var tries = [base, base + ".tsx", base + ".ts", base + ".jsx", base + ".js", base + "/index.tsx", base + "/index.ts", base + "/index.js"];
  for (var i = 0; i < tries.length; i++) if (defs[tries[i]]) return tries[i];
  throw new Error("Can't find \\"" + request + "\\" (imported from " + from + ")");
}`;

const LOADER = `${RESOLVE}
var __cache = {};
function __load(path) {
  if (__cache[path]) return __cache[path].exports;
  var module = (__cache[path] = { exports: {} });
  __defs[path](module, module.exports, function (request) {
    return request[0] === "." ? __load(__resolve(__defs, path, request)) : __swiftjsx_require(request);
  });
  return module.exports;
}
function __start(entry) { __load(entry); }`;

const DEV_LOADER = `${RESOLVE}
function __defineExport(exports, name, descriptor) {
  descriptor.configurable = true;
  return Object.defineProperty(exports, name, descriptor);
}
var app = globalThis.__swiftjsx_app;
var update = !!app;
if (!app) app = globalThis.__swiftjsx_app = { defs: {}, versions: {}, cache: {}, importers: {} };
function __run(path) {
  var module = app.cache[path];
  globalThis.__swiftjsx_hotModule = path;
  try {
    app.defs[path](module, module.exports, function (request) {
      if (request[0] !== ".") return __swiftjsx_require(request);
      var target = __resolve(app.defs, path, request);
      var importers = app.importers[target] || (app.importers[target] = []);
      if (importers.indexOf(path) < 0) importers.push(path);
      return __load(target);
    });
  } finally {
    globalThis.__swiftjsx_hotModule = undefined;
  }
}
function __load(path) {
  if (app.cache[path]) return app.cache[path].exports;
  app.cache[path] = { exports: {} };
  __run(path);
  return app.cache[path].exports;
}
function __acceptsItself(exports) {
  var names = Object.keys(exports).filter(function (name) { return name !== "__esModule"; });
  return names.length > 0 && names.every(function (name) { return __swiftjsx_refresh.isLikelyComponentType(exports[name]); });
}
function __start(entry) {
  var changed = [];
  for (var path in __defs) if (app.versions[path] !== __versions[path]) changed.push(path);
  for (var old in app.cache) if (!__defs[old]) delete app.cache[old];
  app.defs = __defs;
  app.versions = __versions;
  if (!update) return __load(entry);
  var queue = changed, seen = {};
  while (queue.length) {
    var path = queue.shift();
    if (seen[path] || !app.cache[path]) continue;   // not loaded yet: loads when imported
    seen[path] = true;
    __swiftjsx_hotDisposeModule(path);
    __run(path);
    if (!__acceptsItself(app.cache[path].exports)) queue = queue.concat(app.importers[path] || []);
  }
}`;

/**
 * An app being edited: remembers each file's compiled output, so a build
 * after an edit recompiles only the files that changed, then relinks.
 */
export class Project {
  constructor({ dev = true, compiler = true } = {}) {
    this.options = { dev, compiler };
    this.cache = new Map(); // file → { source, result }
  }

  /**
   * files: { "App.tsx": source, … } (paths relative to the app's folder);
   * entry: the file that renders the app; cached: { file: result } from an
   * earlier session (GuestCompiler's disk cache; used as is, so the caller
   * must key them by the file's source and the compiler's options).
   * Returns { bundle, modules, maps, diagnostics, compiled, fresh, timings }:
   * `bundle` is null when there are errors (the last good one keeps running);
   * `fresh` holds the results compiled now, for the caller to cache.
   */
  build(files, entry, cached = {}) {
    const start = now();
    const names = Object.keys(files).filter((f) => SOURCE.test(f)).sort();
    for (const file of this.cache.keys()) if (!(file in files)) this.cache.delete(file);
    const compiled = [];
    const fresh = {};
    for (const file of names) {
      const known = this.cache.get(file);
      if (known && known.source === files[file]) continue;
      if (cached[file]) {
        this.cache.set(file, { source: files[file], result: cached[file] });
        continue;
      }
      const result = compileFile(files[file], file, this.options);
      this.cache.set(file, { source: files[file], result });
      fresh[file] = result;
      compiled.push(file);
    }
    const has = (f) => this.cache.has(f);
    const diagnostics = [];
    for (const file of names) {
      const { source, result } = this.cache.get(file);
      diagnostics.push(...result.diagnostics, ...checkImports(file, result.imports, has, source));
    }
    if (!has(entry)) diagnostics.push({ severity: "error", kind: "import", file: entry, line: 1, column: 1, message: `The entry file ${entry} doesn't exist` });
    const compileTime = now() - start;
    if (diagnostics.some((d) => d.severity === "error")) {
      return { bundle: null, modules: [], maps: {}, diagnostics, compiled, fresh, timings: { compile: compileTime, link: 0 } };
    }
    const linkStart = now();
    const modules = {}, maps = {};
    for (const file of names) {
      const { result } = this.cache.get(file);
      modules[file] = result.code;
      maps[file] = result.map?.mappings ?? "";
    }
    const linked = link(modules, entry, this.options);
    return { bundle: linked.bundle, modules: linked.modules, maps, diagnostics, compiled, fresh, timings: { compile: compileTime, link: now() - linkStart } };
  }
}

export function createProject(options) {
  return new Project(options);
}
