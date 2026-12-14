import Darwin
import SwiftJSX
import SwiftJSXCompiler
import SwiftUI

/// M1 on the phone.
/// - Bench: times GuestCompiler and TypeChecker (the M1 classes, not the
///   spikes) on three example apps at launch. Lines also go to stdout
///   (BENCH …) and Documents/bench.log.
/// - Live: compiles an example app on the phone, runs it as a guest, and
///   hot-updates it with an edit while the type checker re-checks it.
///   Launched with `--live <app>`, it does that by itself and saves
///   Documents/live.log, live-before.png and live-after.png.
@main
struct M1BenchApp: App {
    @State private var tab = ProcessInfo.processInfo.arguments.contains("--live") ? 1 : 0

    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                Tab("Bench", systemImage: "stopwatch", value: 0) { if tab == 0 { BenchView() } }
                Tab("Live", systemImage: "hammer", value: 1) { LiveView() }
            }
        }
    }
}

// MARK: - Live

struct LiveView: View {
    @State private var app = "hacker-news"
    @State private var session: LiveSession?
    private let auto: String? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--live"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("App", selection: $app) {
                    ForEach(["hacker-news", "recipes", "calculator"], id: \.self) { Text($0) }
                }
                Button("Run") { Task { await run() } }
                Button("Edit") { Task { await session?.edit() } }.disabled(session == nil)
            }
            .padding(.horizontal)
            if let session {
                Text(session.status)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                ReactView(runtime: session.runtime)
            } else {
                Spacer()
            }
        }
        .task {
            guard let auto else { return }
            app = auto
            await run()
            await autoEdit()
        }
    }

    /// --live: wait for the app to render, screenshot, edit, screenshot.
    private func autoEdit() async {
        guard let session else { return }
        var log = [session.status]
        func settle() async {
            try? await Task.sleep(for: .seconds(3))
        }
        func save(_ name: String) {
            if let png = session.runtime.screenshot() { try? png.write(to: URL.documentsDirectory.appendingPathComponent(name)) }
        }
        await settle()
        log.append(session.status)
        save("live-before.png")
        await session.edit()
        await settle()
        log.append(session.status)
        log.append("banner shown: \(session.runtime.viewTree().allText.contains { $0.hasPrefix("Edited on the phone") })")
        log.append("error: \(session.runtime.error ?? "none")")
        save("live-after.png")
        try? log.joined(separator: "\n").write(to: URL.documentsDirectory.appendingPathComponent("live.log"), atomically: true, encoding: .utf8)
        print("LIVE " + log.joined(separator: "\nLIVE "))
    }

    private func run() async {
        session?.close()
        session = nil
        session = await LiveSession.start(app)
    }
}

@MainActor @Observable
final class LiveSession {
    let runtime: JSXRuntime
    var status = ""
    @ObservationIgnored private let compiler = GuestCompiler()
    @ObservationIgnored private let checker = TypeChecker()
    @ObservationIgnored private var files: [String: String]
    @ObservationIgnored private var edits = 0
    private static let sourceURL = URL(string: "swiftjsx-app://live/app.js")!

    private init(name: String, files: [String: String]) {
        self.files = files
        let hosts = ["hacker-news": ["hn.algolia.com"], "recipes": ["www.themealdb.com"]][name] ?? []
        runtime = JSXRuntime(guest: GuestPolicy(
            appID: "live.\(name)",
            storageDirectory: URL.documentsDirectory.appendingPathComponent("guests/\(name)"),
            network: .hosts(hosts)))
    }

    static func start(_ name: String) async -> LiveSession? {
        guard var files = try? exampleSources(name) else { return nil }
        // A component module between the entry and the app, so an edit to it
        // hot-updates in place (an entry module only re-runs).
        files["main.tsx"] = "import { render } from \"swiftjsx\";\nimport { Shell } from \"./Shell\";\nrender(<Shell />);\n"
        files["Shell.tsx"] = shell(label: "")
        let session = LiveSession(name: name, files: files)
        Task { try? await session.checker.warmUp() }
        await session.rebuild(first: true)
        return session
    }

    /// The edit a person (later, the agent) would make: a banner above the app.
    func edit() async {
        edits += 1
        files["Shell.tsx"] = Self.shell(label: "Edited on the phone (\(edits))")
        await rebuild(first: false)
    }

    func close() {
        runtime.close()
        compiler.close()
        checker.close()
    }

    private func rebuild(first: Bool) async {
        let start = ContinuousClock.now
        do {
            let build = try await compiler.build(files: files, entry: "main.tsx")
            guard let bundle = build.bundle else {
                status = build.errors.map(\.description).joined(separator: "\n")
                return
            }
            runtime.symbolicate = { build.sourceMap.symbolicate($0, sourceURL: Self.sourceURL.absoluteString) }
            if first { runtime.load(app: bundle, sourceURL: Self.sourceURL) } else { runtime.hotUpdate(app: bundle, sourceURL: Self.sourceURL) }
            status = "built in \(ms(start.duration(to: .now))) (\(build.compiledFiles.count) files compiled); type-checking…"
            let built = status
            let check = try await checker.check(files: files)
            status = built.replacingOccurrences(of: "type-checking…", with: "checked \(check.checkedFiles.count) files in \(ms(check.duration)): \(check.errors.count) errors")
        } catch {
            status = "\(error)"
        }
    }

    private static func shell(label: String) -> String {
        """
        import type { FC } from "react";
        import { Text, VStack } from "swiftjsx";
        import * as app from "./App";

        const Root = Object.values(app).find((v) => typeof v === "function") as FC;
        const label: string = \(String(reflecting: label));

        export function Shell() {
          return (
            <VStack spacing={0}>
              {label ? <Text padding={8} foregroundStyle="white" background="orange">{label}</Text> : null}
              <Root />
            </VStack>
          );
        }
        """
    }
}

// MARK: - Bench

struct BenchView: View {
    @State private var lines: [String] = ["running…"]

    var body: some View {
        ScrollView {
            Text(lines.joined(separator: "\n"))
                .font(.system(size: 11, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .task { await run() }
    }

    private func log(_ line: String) {
        print("BENCH \(line)")
        lines.append(line)
        try? lines.joined(separator: "\n").write(to: URL.documentsDirectory.appendingPathComponent("bench.log"), atomically: true, encoding: .utf8)
    }

    private func run() async {
        do {
            try await bench()
        } catch {
            log("error: \(error)")
        }
        log("done")
    }

    private func bench() async throws {
        log("footprint before: \(footprint())")
        let compiler = GuestCompiler()
        var t = ContinuousClock.now
        try await compiler.warmUp()
        log("compiler warm-up: \(ms(t.duration(to: .now))), footprint \(footprint())")
        var apps: [(String, [String: String])] = []
        for name in ["hacker-news", "calculator", "recipes"] {
            apps.append((name, try exampleSources(name)))
        }
        for (name, files) in apps {
            t = .now
            let build = try await compiler.build(files: files, entry: "main.tsx")
            let lines = files.values.reduce(0) { $0 + $1.split(separator: "\n", omittingEmptySubsequences: false).count }
            log("\n\(name): \(files.count) files, \(lines) lines")
            log("  build: \(ms(t.duration(to: .now))) (compile \(ms(build.compileTime)), link \(ms(build.linkTime))), \(build.errors.count) errors, \(build.warnings.count) warnings")
            let largest = files.max { $0.value.count < $1.value.count }!.key
            var edits: [Duration] = []
            for i in 0..<5 {
                var edited = files
                edited[largest]! += "\nexport const __edit\(i) = \(i);\n"
                t = .now
                _ = try await compiler.build(files: edited, entry: "main.tsx")
                edits.append(t.duration(to: .now))
            }
            log("  edit \(largest): \(ms(median(edits))) (\(edits.map(ms).joined(separator: ", ")))")
        }
        log("footprint after builds: \(footprint())")
        compiler.close()

        let checker = TypeChecker()
        t = .now
        try await checker.warmUp()
        log("\ntype checker warm-up: \(ms(t.duration(to: .now))), footprint \(footprint())")
        for (name, files) in apps {
            t = .now
            let first = try await checker.check(files: files)
            log("\n\(name): first check \(ms(t.duration(to: .now))), \(first.errors.count) errors, footprint \(footprint())")
            let largest = files.max { $0.value.count < $1.value.count }!.key
            var edits: [Duration] = []
            var checked = 0
            for i in 0..<5 {
                var edited = files
                edited[largest]! += "\nexport const __edit\(i) = \(i);\n"
                t = .now
                checked = try await checker.check(files: edited).checkedFiles.count
                edits.append(t.duration(to: .now))
            }
            log("  re-check after editing \(largest) (\(checked) of \(files.count) files): \(ms(median(edits))) (\(edits.map(ms).joined(separator: ", ")))")
        }
        log("footprint with the checker open: \(footprint())")
        checker.close()
        try await Task.sleep(for: .seconds(1))
        log("footprint after closing it: \(footprint())")
    }

    private func median(_ values: [Duration]) -> Duration { values.sorted()[values.count / 2] }
}

// MARK: - Shared

/// An example app's files (bundled as folder resources), plus an entry that
/// renders its root component.
func exampleSources(_ name: String) throws -> [String: String] {
    let folder = Bundle.main.resourceURL!.appendingPathComponent(name).appendingPathComponent("source")
    var files: [String: String] = [:]
    for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) where file.hasSuffix(".ts") || file.hasSuffix(".tsx") {
        files[file] = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
    }
    files["main.tsx"] = """
    import type { FC } from "react";
    import * as app from "./App";
    import { render } from "swiftjsx";
    const Root = Object.values(app).find((v) => typeof v === "function") as FC;
    render(<Root />);
    """
    return files
}

func ms(_ duration: Duration) -> String { String(format: "%.0f ms", duration / .milliseconds(1)) }

func footprint() -> String {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? "\(info.phys_footprint >> 20) MB" : "?"
}
