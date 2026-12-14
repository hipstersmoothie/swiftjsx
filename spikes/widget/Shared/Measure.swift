import Darwin
import Foundation
import JavaScriptCore
import SwiftJSX

/// Memory of a widget-sized render, stage by stage. Run in the app and in the
/// widget extension (whose memory limit is what we're testing).
@MainActor
enum WidgetMeasure {
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    /// Memory left before the process is killed (its jetsam limit minus its footprint).
    static func availableMB() -> Double { Double(os_proc_available_memory()) / 1_048_576 }

    static func line(_ stage: String) -> String {
        let used = footprintMB(), left = availableMB()
        return String(format: "%@: %.1f MB used, %.1f MB left (limit ≈ %.0f MB)", stage, used, left, used + left)
    }

    /// Runs the stages; `log` gets one line per stage.
    static func run(log: @escaping (String) -> Void) async {
        log(line("baseline"))
        let resources = Bundle.main.url(forResource: "SwiftJSX_SwiftJSX", withExtension: "bundle").flatMap(Bundle.init(url:))
        let runtimeSource = resources?.url(forResource: "runtime.production", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let appSource = Bundle.main.url(forResource: "widget-app", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        log("runtime.production.js \(runtimeSource.utf8.count / 1024) KB, widget-app.js \(appSource.utf8.count) B")

        // 1. Bare JavaScriptCore: one context, the production runtime evaluated.
        do {
            let context = JSContext()!
            log(line("JSContext"))
            let start = Date()
            context.evaluateScript("var __swiftjsx_modules = {}; var __native = { commit(){}, command(){}, schedule(){}, cancel(){}, log(){}, fatal(){} }; var __web = {};")
            context.evaluateScript(runtimeSource)
            log(line(String(format: "+ runtime.production.js (%.0f ms)", Date().timeIntervalSince(start) * 1000)))
            JSGarbageCollect(context.jsGlobalContextRef)
        }
        log(line("bare context released"))

        // 2. The engine: a guest runtime renders the app headless.
        let policy = GuestPolicy(appID: "widget.spike", storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("widget.spike"))
        let start = Date()
        let runtime = JSXRuntime(guest: policy)
        log(line("JSXRuntime made (JS thread, VM, worklet VM)"))
        runtime.load(app: appSource)
        while runtime.lastCommit == nil || runtime.lastCommit!.duration(to: .now) < .milliseconds(50) {
            if let error = runtime.error { log("error: \(error)"); break }
            if Date().timeIntervalSince(start) > 5 { log("timed out"); break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        let tree = runtime.viewTree()
        log(line(String(format: "rendered headless (%.0f ms, %d texts)", Date().timeIntervalSince(start) * 1000, tree.allText.count)))
        runtime.close()
        try? await Task.sleep(for: .milliseconds(300))
        log(line("closed"))
    }
}
