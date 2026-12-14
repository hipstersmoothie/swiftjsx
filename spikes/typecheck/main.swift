import Foundation
// macOS: swiftc -O Host.swift main.swift -o build/bench
//   && codesign -f -s - --entitlements allow-jit.entitlements build/bench
//   build/bench .                    JIT on
//   JSC_useJIT=false build/bench .   no JIT (like JavaScriptCore inside an iOS app)
let here = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let script = try String(contentsOf: here.appendingPathComponent("bench.js"), encoding: .utf8)
runBench(script, resources: here.appendingPathComponent("build")) { print($0) }
