// The on-device type checker: a TypeScript language service over an in-memory
// file system holding only what guest apps can use (build.mjs), plus the app.
// Runs after typescript.js (TypeScript 6, global `ts`) in its own JSContext;
// Sources/SwiftJSXCompiler/TypeChecker.swift drives it through
// `SwiftJSXTypeChecker`. Lessons from spikes/typecheck:
//  - Module resolution asks about directories with a trailing slash
//    ("…/react/" for `import "./"` in React's jsx-runtime.d.ts); without
//    handling it, `key` is quietly rejected on every component.
//  - Re-checking only the edited file misses errors in the files that import
//    it: check the edited files and everything that imports them.
//  - Warm it (load, then check a small file that pulls in React and SwiftJSX)
//    while the user is still looking at the app, so the first real check is quick.
(function () {
  var APP = "/app/";
  var SOURCE = /\.(tsx|ts)$/;

  function create(guestLibs, swiftjsxTypes) {
    var files = Object.assign({}, guestLibs, swiftjsxTypes);
    var directories = {};
    function addDirectories(path) {
      var parts = path.split("/");
      for (var i = 1; i < parts.length; i++) directories[parts.slice(0, i).join("/") || "/"] = true;
    }
    Object.keys(files).forEach(addDirectories);
    var versions = {};
    var appFiles = [];
    var options = {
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
    var trim = function (p) { return p.length > 1 ? p.replace(/\/$/, "") : p; };
    var host = {
      getScriptFileNames: function () { return appFiles; },
      getScriptVersion: function (p) { return String(versions[p] || 0); },
      getScriptSnapshot: function (p) { return p in files ? ts.ScriptSnapshot.fromString(files[p]) : undefined; },
      getCurrentDirectory: function () { return "/app"; },
      getCompilationSettings: function () { return options; },
      getDefaultLibFileName: function () { return "/lib/lib.d.ts"; },
      fileExists: function (p) { return p in files; },
      readFile: function (p) { return files[p]; },
      directoryExists: function (p) { return trim(p) in directories; },
      getDirectories: function (p) {
        var prefix = trim(p) + "/", out = {};
        Object.keys(directories).forEach(function (d) {
          if (d.length > prefix.length && d.indexOf(prefix) === 0 && d.slice(prefix.length).indexOf("/") < 0) out[d.slice(prefix.length)] = true;
        });
        return Object.keys(out);
      },
      realpath: function (p) { return p; },
      useCaseSensitiveFileNames: function () { return true; },
    };
    var service = ts.createLanguageService(host, ts.createDocumentRegistry());
    var imports = {};   // app file → app files it imports

    function resolve(from, request) {
      if (request[0] !== ".") return null;
      var parts = from.split("/").slice(0, -1);
      request.split("/").forEach(function (p) { if (p === "..") parts.pop(); else if (p !== ".") parts.push(p); });
      var base = parts.join("/");
      var tries = [base, base + ".tsx", base + ".ts", base + "/index.tsx", base + "/index.ts"];
      for (var i = 0; i < tries.length; i++) if (appFiles.indexOf(tries[i]) >= 0) return tries[i];
      return null;
    }

    function scanImports(path) {
      imports[path] = ts.preProcessFile(files[path], true, true).importedFiles
        .map(function (f) { return resolve(path, f.fileName); })
        .filter(Boolean);
    }

    /** Replaces the app's files ({ "App.tsx": source }); returns the paths that changed. */
    function setFiles(app) {
      var changed = [];
      var next = Object.keys(app).filter(function (p) { return SOURCE.test(p); }).map(function (p) { return APP + p; });
      var added = next.some(function (p) { return appFiles.indexOf(p) < 0; });
      appFiles.forEach(function (p) {
        if (next.indexOf(p) < 0) {
          // What imported a deleted file is affected too (the edge goes with the rescan below).
          appFiles.forEach(function (f) { if ((imports[f] || []).indexOf(p) >= 0 && changed.indexOf(f) < 0) changed.push(f); });
          delete files[p]; delete imports[p]; versions[p] = (versions[p] || 0) + 1; changed.push(p);
        }
      });
      next.forEach(function (p) {
        var text = app[p.slice(APP.length)];
        if (files[p] === text) return;
        files[p] = text;
        addDirectories(p);
        versions[p] = (versions[p] || 0) + 1;
        changed.push(p);
      });
      var removed = appFiles.some(function (p) { return next.indexOf(p) < 0; });
      appFiles = next;
      // A new or deleted file changes how other files' imports resolve: an
      // import of a file that didn't exist yet becomes an edge, so the file
      // with it is re-checked as an importer.
      next.forEach(function (p) { if (added || removed || !imports[p] || changed.indexOf(p) >= 0) scanImports(p); });
      return changed;
    }

    /** `paths` and every app file that imports one of them, directly or not. */
    function withImporters(paths) {
      var out = {}, queue = paths.slice();
      while (queue.length) {
        var path = queue.shift();
        if (out[path]) continue;
        out[path] = true;
        appFiles.forEach(function (f) { if ((imports[f] || []).indexOf(path) >= 0) queue.push(f); });
      }
      return Object.keys(out).filter(function (p) { return appFiles.indexOf(p) >= 0; }).sort();
    }

    function toDiagnostic(d) {
      var file = d.file ? d.file.fileName : "";
      var position = d.file && d.start !== undefined ? d.file.getLineAndCharacterOfPosition(d.start) : { line: 0, character: 0 };
      var line = position.line + 1, column = position.character + 1;
      return {
        severity: d.category === ts.DiagnosticCategory.Error ? "error" : "warning",
        kind: "type",
        file: file.indexOf(APP) === 0 ? file.slice(APP.length) : file,
        line: line,
        column: column,
        message: ts.flattenDiagnosticMessageText(d.messageText, "\n"),
        frame: d.file ? codeFrame(d.file.text, line, column) : undefined,
      };
    }

    return {
      /**
       * Updates the app's files and checks what an edit could have affected:
       * the files that changed and everything that imports them (`all`: every
       * file). Returns JSON: { diagnostics, checked, ms }.
       */
      check: function (appJSON, all) {
        var start = Date.now();
        var changed = setFiles(JSON.parse(appJSON));
        // Generated declarations (gadget-data.d.ts) aren't imported: when they
        // change, anything could be affected.
        var declarations = changed.some(function (p) { return /\.d\.ts$/.test(p); });
        var targets = all || declarations ? appFiles.slice() : withImporters(changed);
        var diagnostics = [];
        targets.forEach(function (p) {
          diagnostics = diagnostics.concat(service.getSyntacticDiagnostics(p), service.getSemanticDiagnostics(p));
        });
        return JSON.stringify({
          diagnostics: diagnostics.map(toDiagnostic),
          checked: targets.map(function (p) { return p.slice(APP.length); }),
          ms: Date.now() - start,
        });
      },
      dispose: function () { service.dispose(); },
    };
  }

  /** A few lines around `line` with a caret under `column` (both 1-based). */
  function codeFrame(source, line, column) {
    var lines = source.split("\n");
    var from = Math.max(1, line - 2), to = Math.min(lines.length, line + 2);
    var width = String(to).length;
    var out = [];
    for (var n = from; n <= to; n++) {
      var number = String(n);
      while (number.length < width) number = " " + number;
      out.push((n === line ? ">" : " ") + " " + number + " | " + (lines[n - 1] || ""));
      if (n === line) out.push("  " + " ".repeat(width) + " | " + " ".repeat(Math.max(0, column - 1)) + "^");
    }
    return out.join("\n");
  }

  globalThis.SwiftJSXTypeChecker = { create: create };
})();
