import Darwin
import Foundation
import JavaScriptCore

/// Runs a bench script in a fresh JSContext with a few host functions:
/// __now() (ms), __log(text), __load(name) (evaluates <resources>/<name>.js,
/// returns ms), __read(name) (text of <resources>/<name>), __footprintMB(), __gc().
func runBench(_ script: String, resources: URL, log: @escaping (String) -> Void) {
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
    let read: @convention(block) (String) -> String = { name in
        (try? String(contentsOf: resources.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }
    let footprint: @convention(block) () -> Double = { Double(physFootprint()) / 1_048_576 }
    let gc: @convention(block) () -> Void = { JSGarbageCollect(context.jsGlobalContextRef) }
    for (name, block) in [("__now", now as Any), ("__log", logBlock), ("__load", load), ("__read", read), ("__footprintMB", footprint), ("__gc", gc)] {
        context.setObject(block, forKeyedSubscript: name as NSString)
    }
    let quiet: @convention(block) () -> Void = {}
    let console = JSValue(newObjectIn: context)!
    for name in ["log", "warn", "error", "info", "debug"] { console.setObject(quiet, forKeyedSubscript: name as NSString) }
    context.setObject(console, forKeyedSubscript: "console" as NSString)
    context.evaluateScript(script, withSourceURL: URL(string: "spike://bench.js"))
}

func physFootprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
}
