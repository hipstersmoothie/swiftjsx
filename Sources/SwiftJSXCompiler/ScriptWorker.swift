import Foundation
import JavaScriptCore

/// A thread with its own JSContext (and VM), running jobs one at a time.
/// For the compiler and the type checker: long, synchronous JS work that must
/// stay off the main thread and out of the guests' runtimes. The stack is
/// big because Babel and TypeScript recurse deeply.
final class ScriptWorker: @unchecked Sendable {
    private let condition = NSCondition()
    /// A job gets the context, or nil when the worker closed before it ran.
    private var jobs: [(JSContext?) -> Void] = []
    private var closed = false
    private var thread: Thread?

    init(name: String, stackSize: Int = 16 << 20) {
        let thread = Thread { [self] in loop() }
        thread.name = name
        thread.stackSize = stackSize
        thread.qualityOfService = .userInitiated
        self.thread = thread
        thread.start()
    }

    /// Runs `work` on the worker's thread with its context. Throws
    /// `ScriptError.closed` if the worker is closed first.
    func run<T: Sendable>(_ work: @escaping @Sendable (JSContext) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            condition.lock()
            defer { condition.unlock() }
            guard !closed else { return continuation.resume(throwing: ScriptError.closed) }
            jobs.append { context in
                guard let context else { return continuation.resume(throwing: ScriptError.closed) }
                continuation.resume(with: Result { try work(context) })
            }
            condition.signal()
        }
    }

    /// Ends the thread after the job that's running (if any); queued jobs fail
    /// with `ScriptError.closed`. The context and its memory go with it.
    func close() {
        condition.lock()
        closed = true
        condition.signal()
        condition.unlock()
    }

    private func loop() {
        // Created on this thread: a VM's GC timers belong to the thread that made it.
        var context: JSContext? = JSContext()!
        context!.name = thread?.name ?? "SwiftJSX worker"
        while true {
            condition.lock()
            while jobs.isEmpty && !closed { condition.wait() }
            if closed {
                let dropped = jobs
                jobs = []
                condition.unlock()
                for job in dropped { job(nil) }
                break
            }
            let job = jobs.removeFirst()
            condition.unlock()
            autoreleasepool { job(context!) }
        }
        if let ref = context?.jsGlobalContextRef { JSGarbageCollect(ref) }
        context = nil
        thread = nil
    }
}

enum ScriptError: Error, CustomStringConvertible {
    case closed
    case missingResource(String)
    case exception(String)

    var description: String {
        switch self {
        case .closed: "The worker was closed."
        case .missingResource(let name): "\(name) is missing from the package resources. Run `npm run build`."
        case .exception(let message): message
        }
    }
}

extension JSContext {
    /// Evaluates `script` and throws its uncaught exception, if any.
    @discardableResult
    func evaluateOrThrow(_ script: String, sourceURL: String) throws -> JSValue {
        exception = nil
        let value = evaluateScript(script, withSourceURL: URL(string: sourceURL))
        if let exception { throw ScriptError.exception(Self.describe(exception)) }
        return value ?? JSValue(undefinedIn: self)
    }

    /// Calls the global function `name` with `arguments`; throws its exception.
    func callOrThrow(_ name: String, _ arguments: [Any]) throws -> JSValue {
        exception = nil
        let value = objectForKeyedSubscript(name)?.call(withArguments: arguments)
        if let exception { throw ScriptError.exception(Self.describe(exception)) }
        return value ?? JSValue(undefinedIn: self)
    }

    static func describe(_ exception: JSValue) -> String {
        let stack = exception.objectForKeyedSubscript("stack")?.toString() ?? ""
        return "\(exception.toString() ?? "error")\(stack.isEmpty || stack == "undefined" ? "" : "\n\(stack)")"
    }
}
