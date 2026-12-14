import Foundation

/// A problem in an app's source, at a `file:line:column` in the app's folder:
/// from the compiler (syntax, imports, React Compiler bail-outs), the type
/// checker, or a runtime error mapped back through the build's source map.
public struct Diagnostic: Codable, Sendable, Hashable, CustomStringConvertible {
    public enum Severity: String, Codable, Sendable { case error, warning }
    public enum Kind: String, Codable, Sendable {
        /// The file doesn't parse.
        case syntax
        /// An import that won't resolve (a missing file, a library that isn't preinstalled).
        case `import`
        /// The React Compiler left a component or hook unmemoized (a rule it breaks).
        case reactCompiler
        /// A TypeScript type error.
        case type
    }

    public var severity: Severity
    public var kind: Kind
    /// Relative to the app's folder ("App.tsx", "screens/Home.tsx").
    public var file: String
    /// 1-based.
    public var line: Int
    /// 1-based.
    public var column: Int
    public var message: String
    /// The lines around the problem, with a caret under it.
    public var frame: String?

    public init(severity: Severity, kind: Kind, file: String, line: Int, column: Int, message: String, frame: String? = nil) {
        self.severity = severity
        self.kind = kind
        self.file = file
        self.line = line
        self.column = column
        self.message = message
        self.frame = frame
    }

    /// `file:line:column: severity: message`, then the frame (for the agent and logs).
    public var description: String {
        "\(file):\(line):\(column): \(severity.rawValue): \(message)" + (frame.map { "\n\($0)" } ?? "")
    }
}
