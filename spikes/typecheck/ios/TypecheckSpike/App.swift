import SwiftUI

/// Runs bench.js (the on-phone type-check spike) at launch and shows its log.
/// Lines are also printed with a BENCH prefix for `devicectl … --console`
/// and saved to Documents/bench.log.
@main
struct TypecheckSpikeApp: App {
    @State private var lines: [String] = ["running…"]

    var body: some Scene {
        WindowGroup {
            ScrollView {
                Text(lines.joined(separator: "\n"))
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .task { start() }
        }
    }

    private func start() {
        let resources = Bundle.main.resourceURL!
        // Also saved to Documents/bench.log, for `devicectl device copy from`.
        let logFile = URL.documentsDirectory.appendingPathComponent("bench.log")
        let thread = Thread {
            var log = ""
            let script = (try? String(contentsOf: resources.appendingPathComponent("bench.js"), encoding: .utf8)) ?? ""
            runBench(script, resources: resources) { line in
                print("BENCH \(line)")
                log += line + "\n"
                try? log.write(to: logFile, atomically: true, encoding: .utf8)
                DispatchQueue.main.async { lines.append(line) }
            }
            print("BENCH done")
            DispatchQueue.main.async { lines.append("done") }
        }
        thread.stackSize = 16 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
    }
}
