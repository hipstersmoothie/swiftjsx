import Foundation

/// A position in an app's source.
public struct SourcePosition: Sendable, Hashable, CustomStringConvertible {
    /// Relative to the app's folder.
    public var file: String
    /// 1-based.
    public var line: Int
    /// 1-based.
    public var column: Int

    public var description: String { "\(file):\(line):\(column)" }
}

/// Maps positions in a built bundle back to the app's files: each module's
/// place in the bundle, and the Babel source map of its compiled code.
public struct BundleSourceMap: Sendable {
    struct Segment: Sendable {
        var column: Int, sourceLine: Int, sourceColumn: Int
    }
    struct Module: Sendable {
        var file: String
        /// Bundle line (1-based) of the module's first compiled line.
        var line: Int
        /// Per generated line, its segments sorted by column (0-based values).
        var lines: [[Segment]]
    }
    private let modules: [Module]

    init(modules: [(file: String, line: Int)], mappings: [String: String]) {
        self.modules = modules
            .map { Module(file: $0.file, line: $0.line, lines: Self.decode(mappings[$0.file] ?? "")) }
            .sorted { $0.line < $1.line }
    }

    /// The source position of 1-based `line`/`column` in the bundle (as JavaScriptCore reports them).
    public func originalPosition(line: Int, column: Int) -> SourcePosition? {
        guard let module = modules.last(where: { $0.line <= line }) else { return nil }
        let generated = line - module.line
        guard generated >= 0, generated < module.lines.count else { return nil }
        let segments = module.lines[generated]
        guard !segments.isEmpty else { return nil }
        let target = column - 1
        let segment = segments.last(where: { $0.column <= target }) ?? segments[0]
        return SourcePosition(file: module.file, line: segment.sourceLine + 1, column: segment.sourceColumn + 1)
    }

    /// Rewrites `<sourceURL>:line:column` in `text` (an error's stack) as
    /// `file:line:column` in the app's source.
    public func symbolicate(_ text: String, sourceURL: String) -> String {
        let pattern = NSRegularExpression.escapedPattern(for: sourceURL) + #":(\d+):(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: text),
                  let line = Int(text[Range(match.range(at: 1), in: text)!]),
                  let column = Int(text[Range(match.range(at: 2), in: text)!]),
                  let position = originalPosition(line: line, column: column) else { continue }
            result.replaceSubrange(range, with: position.description)
        }
        return result
    }

    /// Decodes a source map's `mappings` (base64 VLQ) for a single-source map.
    static func decode(_ mappings: String) -> [[Segment]] {
        var lines: [[Segment]] = []
        var current: [Segment] = []
        var sourceLine = 0, sourceColumn = 0
        var column = 0
        var fields: [Int] = []
        var value = 0, shift = 0

        func endSegment() {
            if fields.count >= 4 {
                column += fields[0]
                sourceLine += fields[2]
                sourceColumn += fields[3]
                current.append(Segment(column: column, sourceLine: sourceLine, sourceColumn: sourceColumn))
            } else if let first = fields.first {
                column += first
            }
            fields.removeAll(keepingCapacity: true)
        }
        for byte in mappings.utf8 {
            switch byte {
            case UInt8(ascii: ","):
                endSegment()
            case UInt8(ascii: ";"):
                endSegment()
                lines.append(current.sorted { $0.column < $1.column })
                current = []
                column = 0
            default:
                guard byte < 128, let digit = base64[Int(byte)] else { continue }
                value += (digit & 31) << shift
                if digit & 32 != 0 {
                    shift += 5
                } else {
                    fields.append(value & 1 == 1 ? -(value >> 1) : value >> 1)
                    value = 0
                    shift = 0
                }
            }
        }
        endSegment()
        lines.append(current.sorted { $0.column < $1.column })
        return lines
    }

    private static let base64: [Int?] = {
        var table = [Int?](repeating: nil, count: 128)
        for (index, char) in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8.enumerated() {
            table[Int(char)] = index
        }
        return table
    }()
}
