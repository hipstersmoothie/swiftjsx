// Resources for the on-device type checker (checker.js; Swift side:
// Sources/SwiftJSXCompiler/TypeChecker.swift). Used by scripts/build.mjs.
//
//   typescript.js       TypeScript 6.0.3, the last TypeScript written in JS
//                       (7 is native Go): the npm alias `typescript6`, minified.
//   guest-libs.json     what apps can use besides SwiftJSX, as { path: text }: the
//                       ES2023 libs (no DOM), React's types and the preinstalled
//                       libraries' types: exactly the .d.ts files TypeScript
//                       loads for them, found by asking it (date-fns alone ships
//                       hundreds an app can't reach).
//   swiftjsx-types.json SwiftJSX's declarations (dist/types, from npm run
//                       build:types), with the native SDK stubbed: guests don't get it.
//
// The first two only change when a version does; the third is small.
import * as esbuild from "esbuild";
import ts from "typescript6";
import { readdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { LIBRARIES } from "../../cli/libraries.mjs";

const require = createRequire(import.meta.url);
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
export const OPTIONS = {
  target: ts.ScriptTarget.ES2022,
  module: ts.ModuleKind.ESNext,
  moduleResolution: ts.ModuleResolutionKind.Bundler,
  jsx: ts.JsxEmit.ReactJSX,
  strict: true,
  skipLibCheck: true,
  noEmit: true,
  types: [],
  lib: ["lib.es2023.d.ts", "lib.es2023.intl.d.ts"],
};

export async function buildTypeCheckerResources(outDir) {
  const typescript = await esbuild.build({
    entryPoints: [require.resolve("typescript6/lib/typescript.js")],
    minify: true,
    legalComments: "none",
    logLevel: "warning",
    write: false,
  });
  await writeFile(path.join(outDir, "typescript.js"), typescript.outputFiles[0].contents);
  await writeFile(path.join(outDir, "guest-libs.json"), JSON.stringify(await guestLibs()));
  await writeFile(path.join(outDir, "swiftjsx-types.json"), JSON.stringify(await swiftjsxTypes()));
}

/** The libs and package declarations TypeScript reads for a file that imports everything apps can. */
async function guestLibs() {
  const probe = path.join(root, "__swiftjsx_probe.tsx");
  const text = ["react", "react/jsx-runtime", "react/jsx-dev-runtime", ...LIBRARIES]
    .map((name, i) => `import * as m${i} from ${JSON.stringify(name)};`).join("\n") + "\nexport const x = <div />;\n";
  const host = ts.createCompilerHost(OPTIONS);
  const getSourceFile = host.getSourceFile;
  host.getSourceFile = (file, ...rest) => file === probe ? ts.createSourceFile(file, text, ts.ScriptTarget.ES2022, true) : getSourceFile(file, ...rest);
  host.fileExists = ((exists) => (file) => file === probe || exists(file))(host.fileExists);
  const program = ts.createProgram([probe], OPTIONS, host);
  const missing = program.getSemanticDiagnostics(program.getSourceFile(probe)).filter((d) => d.code === 2307);
  if (missing.length) throw new Error(`type checker: can't find types for ${missing.map((d) => ts.flattenDiagnosticMessageText(d.messageText, " ")).join("; ")}`);

  const files = {};
  const libDir = path.dirname(require.resolve("typescript6/lib/typescript.js"));
  const packageRoots = new Set();
  for (const source of program.getSourceFiles()) {
    if (source.fileName === probe) continue;
    if (source.fileName.startsWith(libDir)) {
      files[`/lib/${path.basename(source.fileName)}`] = source.text;
      continue;
    }
    const rel = path.relative(path.join(root, "node_modules"), source.fileName);
    if (rel.startsWith("..")) throw new Error(`type checker: unexpected file ${source.fileName}`);
    files[`/node_modules/${rel}`] = source.text;
    const parts = rel.split(path.sep);
    packageRoots.add(parts[0].startsWith("@") ? `${parts[0]}/${parts[1]}` : parts[0]);
  }
  // package.json files: module resolution reads their exports and types.
  for (const name of packageRoots) {
    const json = JSON.parse(await readFile(path.join(root, "node_modules", name, "package.json"), "utf8"));
    const keep = ["name", "version", "type", "main", "module", "types", "typings", "typesVersions", "exports"];
    files[`/node_modules/${name}/package.json`] = JSON.stringify(Object.fromEntries(keep.filter((k) => k in json).map((k) => [k, json[k]])));
  }
  return files;
}

async function swiftjsxTypes() {
  const dir = path.join(root, "dist/types");
  const files = { "/node_modules/swiftjsx/package.json": JSON.stringify({ name: "swiftjsx", types: "index.d.ts" }) };
  for (const file of await walk(dir)) {
    const rel = path.relative(dir, file);
    files[`/node_modules/swiftjsx/${rel}`] = rel === "native-namespace.d.ts"
      ? "// Guest apps don't get the native backend.\nexport interface NativeNamespace { [name: string]: any }\n"
      : await readFile(file, "utf8");
  }
  return files;
}

async function walk(dir, out = []) {
  for (const entry of await readdir(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) await walk(full, out);
    else if (full.endsWith(".d.ts")) out.push(full);
  }
  return out;
}
