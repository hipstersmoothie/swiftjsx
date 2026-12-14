// The preinstalled libraries: npm packages any app can import without bundling
// its own copy (an app built on the phone has no node_modules). Each one ships
// as its own file in the Swift package (Sources/SwiftJSX/Resources/libraries/)
// and is loaded the first time an app imports it, so an app pays only for the
// libraries it uses.
//
// Used by scripts/build.mjs (to build them), cli/bundler.mjs (apps import the
// runtime's copies), js/runtime-entry.ts (to load them) and the on-phone
// compiler and type checker (host/).
export const LIBRARIES = [
  "zustand",
  "zustand/vanilla",
  "zustand/shallow",
  "zustand/react/shallow",
  "zustand/middleware",
  "zustand/middleware/immer",
  "@tanstack/react-query",
  "date-fns",
  "valibot",
  "immer",
  "nanoid",
  "jotai",
  "jotai/utils",
];

/** Resource file name (without .js) for a library: "@tanstack/react-query" → "tanstack__react-query". */
export function libraryFile(name) {
  return name.replace(/^@/, "").replace(/\//g, "__");
}
