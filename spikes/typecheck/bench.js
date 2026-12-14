// Times a TypeScript language service in JavaScriptCore, with only what guest
// apps can use (build/fs.json). The host (Host.swift) defines __now(), __log(),
// __load(name) (evaluates build/<name>.js, returns ms), __read(name) (text of
// build/<name>) and __footprintMB().
(function () {
  function log(line) { __log(line); }
  function ms(x) { return x < 10 ? x.toFixed(1) + " ms" : x.toFixed(0) + " ms"; }
  function mb() { __gc(); return __footprintMB().toFixed(0) + " MB"; }
  function median(xs) { xs = xs.slice().sort(function (a, b) { return a - b; }); return xs[Math.floor(xs.length / 2)]; }
  function time(fn) { var t = __now(); var r = fn(); return [__now() - t, r]; }

  log("footprint before: " + mb());
  var loadTS = __load("typescript");
  log("load typescript.js (8.7 MB): " + ms(loadTS) + ", footprint " + mb() + ", TypeScript " + ts.version);
  var read = time(function () { return JSON.parse(__read("fs.json")); });
  var files = read[1];
  log("read + parse fs.json (" + Object.keys(files).length + " files, 5.9 MB): " + ms(read[0]));

  var directories = {};
  Object.keys(files).forEach(function (p) {
    var parts = p.split("/");
    for (var i = 1; i < parts.length; i++) directories[parts.slice(0, i).join("/") || "/"] = true;
  });
  var options = {
    target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.ESNext, moduleResolution: ts.ModuleResolutionKind.Bundler,
    jsx: ts.JsxEmit.ReactJSX, strict: true, skipLibCheck: true, noEmit: true, types: [],
    lib: ["lib.es2023.d.ts", "lib.es2023.intl.d.ts"],
  };
  // One registry for all apps: like one warm service that checks app after app.
  var registry = ts.createDocumentRegistry();
  var diagnosticText = function (d) {
    var where = d.file ? d.file.fileName + ":" + (d.file.getLineAndCharacterOfPosition(d.start).line + 1) : "";
    return where + " " + ts.flattenDiagnosticMessageText(d.messageText, "\n").split("\n")[0];
  };

  ["hacker-news", "calculator", "recipes"].forEach(function (app, index) {
    var appFiles = Object.keys(files).filter(function (p) { return p.indexOf("/app/" + app + "/") === 0; });
    var lines = function (p) { return files[p].split("\n").length; };
    var total = appFiles.reduce(function (n, p) { return n + lines(p); }, 0);
    var largest = appFiles.reduce(function (a, b) { return lines(a) >= lines(b) ? a : b; });
    var versions = {};
    var host = {
      getScriptFileNames: function () { return appFiles; },
      getScriptVersion: function (p) { return String(versions[p] || 0); },
      getScriptSnapshot: function (p) { return p in files ? ts.ScriptSnapshot.fromString(files[p]) : undefined; },
      getCurrentDirectory: function () { return "/app/" + app; },
      getCompilationSettings: function () { return options; },
      getDefaultLibFileName: function () { return "/lib/lib.d.ts"; },
      fileExists: function (p) { return p in files; },
      readFile: function (p) { return files[p]; },
      directoryExists: function (p) { return p.replace(/(.)\/$/, "$1") in directories; },
      getDirectories: function (p) {
        var prefix = p.replace(/\/$/, "") + "/", out = {};
        Object.keys(directories).forEach(function (d) { if (d.indexOf(prefix) === 0 && d.slice(prefix.length).indexOf("/") < 0 && d.length > prefix.length) out[d.slice(prefix.length)] = true; });
        return Object.keys(out);
      },
      realpath: function (p) { return p; },
      useCaseSensitiveFileNames: function () { return true; },
    };
    var service = ts.createLanguageService(host, registry);
    log("\n" + app + ": " + appFiles.length + " files, " + total + " lines (edit: " + largest.split("/").pop() + ", " + lines(largest) + " lines)");

    var check = function (paths) {
      var all = [];
      paths.forEach(function (p) { all = all.concat(service.getSyntacticDiagnostics(p), service.getSemanticDiagnostics(p)); });
      return all;
    };
    var cold = time(function () { return check(appFiles); });
    log("  " + (index === 0 ? "first check (cold: parses libs, React, SwiftJSX…)" : "first check (libs already parsed)") + ": " + ms(cold[0]) + ", " + cold[1].length + " diagnostics, footprint " + mb());
    cold[1].slice(0, 3).forEach(function (d) { log("    " + diagnosticText(d)); });
    var original = files[largest];

    var editFile = [], editAll = [];
    for (var i = 0; i < 5; i++) {
      files[largest] = original + "\nexport const __edit" + i + " = " + i + ";\n";
      versions[largest] = (versions[largest] || 0) + 1;
      editFile.push(time(function () { return check([largest]); })[0]);
      files[largest] = original + "\nexport const __edit" + i + "b = " + i + ";\n";
      versions[largest]++;
      editAll.push(time(function () { return check(appFiles); })[0]);
    }
    log("  warm re-check after an edit: edited file " + ms(median(editFile)) + " (" + editFile.map(ms).join(", ") + "), whole app " + ms(median(editAll)));

    files[largest] = original.replace(/\n/, '\nconst __wrong: number = "not a number";\n');
    versions[largest]++;
    var broken = time(function () { return check([largest]); });
    log("  edit with a type error: " + ms(broken[0]) + " → " + broken[1].map(diagnosticText).join("; "));
    files[largest] = original;
    versions[largest]++;
    log("  footprint with this app's service open: " + mb());
    service.dispose();
  });
  log("\nfootprint after: " + mb());
})();
