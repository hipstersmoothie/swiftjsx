import Foundation
// macOS: swiftc -O BenchHost.swift main.swift -o build/bench && build/bench
// (JSC_useJIT=false build/bench: no JIT, like JavaScriptCore inside an iOS app.)
let here = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let resources = here.appendingPathComponent("build")
try? FileManager.default.removeItem(at: resources.appendingPathComponent("bench.js"))
try? FileManager.default.copyItem(at: here.appendingPathComponent("bench.js"), to: resources.appendingPathComponent("bench.js"))
_ = runCompilerBench(resources: resources) { print($0) }
