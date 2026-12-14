import Foundation
import JavaScriptCore
import Darwin

/// Runs bench.js in a fresh JSContext. `resources` holds compiler.js,
/// sucrase.js, apps.json and bench.js. Returns the log lines and results JSON.
func runCompilerBench(resources: URL, log: @escaping (String) -> Void) -> String? {
    let context = JSContext()!
    context.exceptionHandler = { _, exception in
        log("JS error: \(exception?.toString() ?? "?") \(exception?.objectForKeyedSubscript("stack")?.toString() ?? "")")
    }
    let start = DispatchTime.now().uptimeNanoseconds
    let now: @convention(block) () -> Double = { Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 }
    let logBlock: @convention(block) (String) -> Void = { log($0) }
    let load: @convention(block) (String) -> Double = { name in
        let source = (try? String(contentsOf: resources.appendingPathComponent("\(name).js"), encoding: .utf8)) ?? ""
        let t = DispatchTime.now().uptimeNanoseconds
        context.evaluateScript(source, withSourceURL: URL(string: "spike://\(name).js"))
        return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
    }
    let footprint: @convention(block) () -> Double = { Double(physFootprint()) / 1_048_576 }
    let save: @convention(block) (String, String) -> Void = { name, text in
        try? text.write(to: resources.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    context.setObject(footprint, forKeyedSubscript: "__footprintMB" as NSString)
    context.setObject(save, forKeyedSubscript: "__save" as NSString)
    context.setObject(now, forKeyedSubscript: "__now" as NSString)
    context.setObject(logBlock, forKeyedSubscript: "__log" as NSString)
    context.setObject(load, forKeyedSubscript: "__load" as NSString)
    let consoleLog: @convention(block) () -> Void = {}
    let console = JSValue(newObjectIn: context)!
    for name in ["log", "warn", "error", "info", "debug"] { console.setObject(consoleLog, forKeyedSubscript: name as NSString) }
    context.setObject(console, forKeyedSubscript: "console" as NSString)
    let apps = (try? String(contentsOf: resources.appendingPathComponent("apps.json"), encoding: .utf8)) ?? "{}"
    context.setObject(context.evaluateScript("(\(apps))"), forKeyedSubscript: "__apps" as NSString)
    let bench = (try? String(contentsOf: resources.appendingPathComponent("bench.js"), encoding: .utf8)) ?? ""
    context.evaluateScript(bench, withSourceURL: URL(string: "spike://bench.js"))
    return context.objectForKeyedSubscript("__benchResults")?.toString()
}

/// The process's memory as iOS counts it against limits (Xcode's gauge).
func physFootprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
}
