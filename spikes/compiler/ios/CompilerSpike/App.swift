import SwiftUI

/// Runs bench.js (the on-phone compiler spike) at launch and shows its log.
/// Lines are also printed with a BENCH prefix for `devicectl … --console`.
@main
struct CompilerSpikeApp: App {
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
        // Babel recurses deeply: give JS a big stack.
        let thread = Thread {
            _ = runCompilerBench(resources: resources) { line in
                print("BENCH \(line)")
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
