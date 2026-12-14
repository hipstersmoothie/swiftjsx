// Times the on-phone compiler in JavaScriptCore. The host (BenchHost.swift)
// defines __now() (ms, high resolution), __log(text), __load(name) (evaluates
// build/<name>.js, returns ms) and __apps (build/apps.json, parsed).
(function () {
  var out = [];
  function log(line) { out.push(line); __log(line); }
  function ms(x) { return x.toFixed(0) + " ms"; }
  function median(xs) { xs = xs.slice().sort(function (a, b) { return a - b; }); return xs[Math.floor(xs.length / 2)]; }
  function lines(text) { return text.split("\n").length; }
  function time(fn) { var t = __now(); var r = fn(); return [__now() - t, r]; }

  var results = {};
  var mb = function () { return __footprintMB().toFixed(0) + " MB"; };
  log("footprint before: " + mb());
  var loadBabel = __load("compiler");
  log("load compiler.js (3.5 MB): " + ms(loadBabel));
  var loadSucrase = __load("sucrase");
  log("load sucrase.js (0.2 MB): " + ms(loadSucrase));
  results.load = { babel: loadBabel, sucrase: loadSucrase };
  log("footprint with both compilers loaded: " + mb());

  var order = ["hacker-news", "calculator", "game2048", "recipes"];
  results.apps = {};
  order.forEach(function (name, index) {
    var app = __apps[name];
    var paths = Object.keys(app.files);
    var total = paths.reduce(function (n, p) { return n + lines(app.files[p]); }, 0);
    var largest = paths.reduce(function (a, b) { return lines(app.files[a]) >= lines(app.files[b]) ? a : b; });
    log(name + ": " + paths.length + " files, " + total + " lines (largest " + largest + ", " + lines(app.files[largest]) + " lines)");
    var r = (results.apps[name] = {});

    // Whole app: first (for the first app, also Babel's own first run) and warm.
    var first = time(function () { return SwiftJSXCompiler.compileApp(app.files, app.entry); });
    r.firstBuild = first[0];
    var skipped = 0, passes = {};
    Object.keys(first[1].files).forEach(function (p) {
      var f = first[1].files[p];
      skipped += f.skipped.length;
      Object.keys(f.timings).forEach(function (k) { passes[k] = (passes[k] || 0) + f.timings[k]; });
    });
    try { new Function(first[1].bundle); r.parses = true; } catch (e) { r.parses = String(e); }
    __save(name + ".bundle.js", first[1].bundle);
    log("  Babel full build" + (index === 0 ? " (cold)" : "") + ": " + ms(first[0]) + "  [" + Object.keys(passes).map(function (k) { return k + " " + ms(passes[k]); }).join(", ") + "]  bundle " + (first[1].bundle.length / 1024).toFixed(0) + " KB, parses: " + r.parses + ", compiler skipped " + skipped);
    var warm = time(function () { return SwiftJSXCompiler.compileApp(app.files, app.entry); });
    r.warmBuild = warm[0];
    log("  Babel full build (warm): " + ms(warm[0]));

    // An edit: recompile the largest file and relink.
    var edits = [], editPasses = {};
    for (var i = 0; i < 5; i++) {
      var source = app.files[largest] + "\n// edit " + i + "\n";
      var t = __now();
      var one = SwiftJSXCompiler.compileFile(source, largest);
      var modules = {}; paths.forEach(function (p) { modules[p] = p === largest ? one.code : "/* cached */"; });
      SwiftJSXCompiler.link(modules, app.entry);
      edits.push(__now() - t);
      Object.keys(one.timings).forEach(function (k) { editPasses[k] = (editPasses[k] || 0) + one.timings[k] / 5; });
    }
    r.edit = median(edits);
    log("  Babel edit of " + largest + ": median " + ms(r.edit) + " (" + edits.map(ms).join(", ") + ")  [" + Object.keys(editPasses).map(function (k) { return k + " " + ms(editPasses[k]); }).join(", ") + "]");

    var noCompiler = time(function () { return SwiftJSXCompiler.compileApp(app.files, app.entry, { compiler: false }); });
    r.noCompilerBuild = noCompiler[0];
    var noCompilerEdit = median([0, 1, 2].map(function (i) { return time(function () { return SwiftJSXCompiler.compileFile(app.files[largest] + "\n//" + i, largest, { compiler: false }); })[0]; }));
    r.noCompilerEdit = noCompilerEdit;
    log("  Babel without React Compiler: full " + ms(noCompiler[0]) + ", edit " + ms(noCompilerEdit));

    var sucraseFull = time(function () { paths.forEach(function (p) { SucraseCompiler.compileFile(app.files[p], p); }); });
    var sucraseEdit = median([0, 1, 2, 3, 4].map(function (i) { return time(function () { return SucraseCompiler.compileFile(app.files[largest] + "\n//" + i, largest); })[0]; }));
    r.sucraseBuild = sucraseFull[0];
    r.sucraseEdit = sucraseEdit;
    log("  Sucrase (TS+JSX+imports only): full " + ms(sucraseFull[0]) + ", edit " + ms(sucraseEdit));
  });
  log("\nfootprint after all builds: " + mb());
  globalThis.__benchResults = JSON.stringify(results);
})();
