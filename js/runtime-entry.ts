// Entry point for runtime.js, which ships inside the Swift package. It holds
// React, the renderer and the component library; app bundles import them from
// `__swiftjsx_modules` instead of bundling their own copies. That split is what
// lets a hot update re-run just the app code against the same React instance.
// Web APIs first: React and npm packages look for them when they load.
import "./web";
// DevTools' hook before React Refresh wraps it (both left out of production).
import "./devtools";
import "./refresh-setup";
import * as React from "react";
import * as JSXRuntime from "react/jsx-runtime";
import * as JSXDevRuntime from "react/jsx-dev-runtime";
import * as CompilerRuntime from "react/compiler-runtime";
import * as SwiftJSX from "./index";
import { LIBRARIES } from "../cli/libraries.mjs";

const modules: Record<string, unknown> = ((globalThis as any).__swiftjsx_modules = {
  react: React,
  "react/jsx-runtime": JSXRuntime,
  "react/jsx-dev-runtime": JSXDevRuntime,
  // Memo cache used by React Compiler output.
  "react/compiler-runtime": CompilerRuntime,
  swiftjsx: SwiftJSX,
});

/**
 * What `import x from "name"` gets in an app: the runtime's own modules, or a
 * preinstalled library, loaded (once) the first time any app code imports it.
 */
(globalThis as any).__swiftjsx_require = (name: string): unknown => {
  if (name in modules) return modules[name];
  if (LIBRARIES.includes(name) && (globalThis as any).__native.loadLibrary(name) && name in modules) return modules[name];
  throw new Error(
    `The module "${name}" isn't available. Apps can import react, swiftjsx and the preinstalled libraries: ${LIBRARIES.join(", ")}.`,
  );
};
