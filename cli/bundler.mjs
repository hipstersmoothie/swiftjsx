// esbuild + Babel setup shared by `swiftjsx build` / `swiftjsx dev` (apps) and
// scripts/build.mjs (this repo: the runtime, test fixtures and the examples).
//
// App bundles don't include React: imports of react, react/jsx-runtime and
// swiftjsx resolve to the runtime's copies (shipped in the Swift package).
// Swift re-runs only app.js on change, so React Refresh can swap components
// and keep their state.
//
// Our own source goes through Babel for the React Compiler (everything),
// worklets and the native-globals check (app code), and React Refresh
// (development app code).

import * as esbuild from "esbuild";
import { transformAsync } from "@babel/core";
import workletsPlugin, { markAutoWorklets } from "./worklets-plugin.mjs";
import nativeGlobalsPlugin from "./native-globals-plugin.mjs";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { LIBRARIES } from "./libraries.mjs";
import { moduleTypeProvider } from "./compiler-types.mjs";

export const common = {
  bundle: true,
  format: "iife",
  target: "es2020",
  define: { "process.env.NODE_ENV": '"development"' },
  logLevel: "info",
  legalComments: "none",
};

// Keep in sync with JSXRuntime.productionBanner.
export const PRODUCTION_BANNER = "/* swiftjsx:production */";

export const production = {
  ...common,
  define: { "process.env.NODE_ENV": '"production"' },
  minify: true,
};

/** React Refresh's runtime refuses to load in production, and DevTools is development-only: leave both out. */
export const withoutRefresh = {
  name: "swiftjsx-without-refresh",
  setup(build) {
    build.onResolve({ filter: /\/(refresh-setup|devtools)$/ }, (args) => ({ path: args.path, namespace: "swiftjsx-empty" }));
    build.onLoad({ filter: /.*/, namespace: "swiftjsx-empty" }, () => ({ contents: "", loader: "js" }));
  },
};

const SHARED = ["react", "react/jsx-runtime", "react/jsx-dev-runtime", "react/compiler-runtime", "swiftjsx", ...LIBRARIES];

/**
 * Resolve shared modules (React, SwiftJSX and the preinstalled libraries) to
 * the runtime's instances instead of bundling them.
 */
export const useRuntimeModules = {
  name: "swiftjsx-runtime-modules",
  setup(build) {
    const filter = new RegExp(`^(${SHARED.map((m) => m.replace(/[/]/g, "\\/")).join("|")})$`);
    build.onResolve({ filter }, (args) => ({ path: args.path, namespace: "swiftjsx-runtime" }));
    build.onLoad({ filter: /.*/, namespace: "swiftjsx-runtime" }, (args) => ({
      contents: `module.exports = globalThis.__swiftjsx_require(${JSON.stringify(args.path)});`,
      loader: "js",
    }));
  },
};

/**
 * Babel pass over our own source (never node_modules):
 *  - React Compiler: auto-memoizes components and hooks, so you don't write
 *    useMemo/useCallback/memo by hand.
 *  - react-refresh (app code only): registers components with React Refresh.
 */
const WORKLET_HINT = /worklet|useAnimatedStyle|useDerivedValue|useAnimatedReaction|useFrameCallback|<Canvas/;

/** `worklets`: true for an app's code, "runtime" for the runtime's own (js/shine.tsx draws with them). */
export function babel({ refresh, dev = true, worklets = false }) {
  return {
    name: refresh ? "babel-app" : dev ? "babel-runtime" : worklets === true ? "babel-app-production" : "babel-production",
    setup(build) {
      const stats = { compiled: 0, skipped: 0 };
      build.onStart(() => {
        stats.compiled = stats.skipped = 0;
      });
      build.onEnd(() => {
        const out = build.initialOptions.outfile ?? build.initialOptions.outdir;
        console.log(`React Compiler → ${out}: ${stats.compiled} memoized, ${stats.skipped} skipped`);
      });
      build.onLoad({ filter: /\.[jt]sx?$/ }, async (args) => {
        if (args.path.includes("node_modules")) return;
        const source = await readFile(args.path, "utf8");
        const file = path.relative(process.cwd(), args.path);
        const options = { filename: args.path, babelrc: false, configFile: false, parserOpts: { plugins: ["jsx", "typescript"] } };
        // Worklets: callbacks that are worklets by position (useAnimatedStyle's)
        // get a "worklet" directive while they're still inline (the compiler
        // hoists them into memoized temporaries); the worklets pass itself runs
        // after the compiler. Before it, its registration call
        // (`__swiftjsx_worklet(fn, code, () => ({ captures }))`) looked to the
        // compiler like render-time calls of everything a worklet captures, so a
        // captured function that touched a ref skipped the whole component.
        // After it, worklets are memoized like any callback (stable, so they
        // aren't re-sent to the main thread every render).
        const hasWorklets = worklets && WORKLET_HINT.test(source);
        const input = hasWorklets ? (await transformAsync(source, { ...options, plugins: [markAutoWorklets] })).code : source;
        const skipped = [];
        const compiled = await transformAsync(input, {
          ...options,
          plugins: [
            ["babel-plugin-react-compiler", reactCompilerOptions(file, stats, dev, skipped)],
            // App code only (the runtime's own code never touches SDK globals).
            ...(worklets && worklets !== "runtime" ? [nativeGlobalsPlugin] : []),
          ],
        });
        if (hasWorklets) {
          compiled.code = (await transformAsync(compiled.code, { ...options, plugins: [workletsPlugin] })).code;
        }
        // React Refresh runs as a second pass over the compiler's *printed*
        // output. In a shared pass it reads hook arguments from source text the
        // compiler's new nodes don't have, so editing `useState(0)` to
        // `useState(10)` would no longer remount the component.
        const result = refresh
          ? await transformAsync(compiled.code, { ...options, plugins: [["react-refresh/babel", { skipEnvCheck: true }]] })
          : compiled;
        if (!refresh) return { contents: result.code, loader: path.extname(args.path).slice(1) };
        // Per-module registration helpers; esbuild keeps top-level vars module-scoped.
        const id = JSON.stringify(refreshModuleId(file));
        // Development: also say so in the app's console when the compiler
        // skipped something (easy to miss in the build log).
        const warnings = skipped.map((s) => `console.warn(${JSON.stringify(`[React Compiler] skipped ${file}:${s.line} (left unmemoized): ${s.reason}`)});\n`).join("");
        const prelude =
          `var $RefreshReg$ = (type, name) => __swiftjsx_refresh.register(type, ${id} + " " + name);\n` +
          `var $RefreshSig$ = __swiftjsx_refresh.signature;\n` + warnings;
        return { contents: prelude + result.code, loader: path.extname(args.path).slice(1) };
      });
    },
  };
}

function reactCompilerOptions(file, stats, dev, skipped = []) {
  return {
    target: "19",
    // Skip (and report) components the compiler can't prove safe; never fail the build.
    panicThreshold: "none",
    environment: !dev ? { moduleTypeProvider } : {
      // Shared values are mutable boxes (compiler-types.mjs).
      moduleTypeProvider,
      // Drop a component's memo cache when its source changes, so a hot update
      // never renders new code against cached JSX from the old code. React 19's
      // dev build already does this when Refresh swaps a component's function;
      // this is the compiler's own safeguard on top. (The compiler only enables
      // it itself when the *build* process has NODE_ENV=development.)
      enableResetCacheOnSourceFileChanges: true,
    },
    logger: {
      logEvent(_filename, event) {
        if (event.kind === "CompileSuccess") stats.compiled++;
        if (event.kind !== "CompileError" && event.kind !== "PipelineError") return;
        stats.skipped++;
        const line = event.fnLoc?.start.line ?? "?";
        const detail = event.detail ?? {};
        const reason = detail.reason ?? detail.options?.reason ?? event.data ?? "unknown reason";
        console.warn(`⚠ React Compiler skipped a function at ${file}:${line} (left unmemoized): ${reason}`);
        skipped.push({ line, reason: String(reason) });
      },
    },
  };
}

/**
 * React Refresh family ids are "<module> <ComponentName>". Test fixtures that
 * simulate an edit live next to the original as `Name.edit1.tsx` and share its id.
 */
function refreshModuleId(file) {
  return file.replace(/\.edit\d+(\.[jt]sx?)$/, "$1");
}

/**
 * Calls `onBundle({ code })` or `onBundle({ error })` after each build of an
 * esbuild context (for the dev server).
 */
export function reportBuilds(onBundle) {
  return {
    name: "swiftjsx-report-builds",
    setup(build) {
      build.onEnd(async (result) => {
        if (result.errors.length) {
          const messages = await esbuild.formatMessages(result.errors, { kind: "error", color: false });
          onBundle({ error: messages.join("\n") });
          return;
        }
        onBundle({ code: await readFile(build.initialOptions.outfile, "utf8") });
      });
    },
  };
}

/** The development app bundle (Fast Refresh, React's warnings). */
export function appDevelopment(entry, outfile, plugins = []) {
  return esbuild.context({
    ...common,
    entryPoints: [entry],
    outfile,
    jsx: "automatic",
    jsxDev: true,
    plugins: [useRuntimeModules, babel({ refresh: true, worklets: true }), ...plugins],
  });
}

/** The production app bundle (React's production build, minified). */
export function appProduction(entry, outfile) {
  return esbuild.context({
    ...production,
    logLevel: "warning",
    entryPoints: [entry],
    outfile,
    banner: { js: PRODUCTION_BANNER },
    jsx: "automatic",
    plugins: [useRuntimeModules, babel({ refresh: false, dev: false, worklets: true })],
  });
}
