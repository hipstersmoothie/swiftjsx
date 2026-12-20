import Foundation
import SwiftJSX
import SwiftJSXCompiler

/// Fixes the agent doesn't need to spend a step on.
enum Autofix {
    /// What React exports that apps use by name.
    static let reactNames: Set<String> = [
        "useState", "useEffect", "useLayoutEffect", "useRef", "useMemo", "useCallback", "useReducer", "useContext",
        "useId", "useTransition", "useDeferredValue", "useSyncExternalStore", "useOptimistic", "useActionState",
        "createContext", "Fragment", "Suspense", "memo", "forwardRef", "startTransition", "lazy",
    ]

    /// Names used without an import, by file: "Cannot find name 'VStack'" for a name
    /// SwiftJSX or React exports. (Cheap models forget one in about every third file.)
    static func missingImports(_ errors: [Diagnostic]) -> [String: [(name: String, module: String)]] {
        var found: [String: [(name: String, module: String)]] = [:]
        for d in errors {
            guard let match = d.message.firstMatch(of: /^Cannot find name '([A-Za-z_$][\w$]*)'/) else { continue }
            let name = String(match.output.1)
            let module = reactNames.contains(name) ? "react" : Docs.valueExports.contains(name) ? "swiftjsx" : nil
            guard let module, !(found[d.file] ?? []).contains(where: { $0.name == name }) else { continue }
            found[d.file, default: []].append((name, module))
        }
        return found
    }

    /// `source` with `names` added to its `import { … } from "module"` (or a new one).
    static func addImports(_ names: [String], from module: String, to source: String) -> String {
        let quoted = "[\"']\(NSRegularExpression.escapedPattern(for: module))[\"']"
        if let regex = try? Regex("import\\s*\\{([^}]*)\\}\\s*from\\s*\(quoted)"),
           let match = source.firstMatch(of: regex), let inside = match.output[1].range {
            let existing = source[inside].split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let all = existing + names.filter { !existing.contains($0) }
            var out = source
            out.replaceSubrange(inside, with: " " + all.joined(separator: ", ") + " ")
            return out
        }
        let line = "import { \(names.joined(separator: ", ")) } from \"\(module)\";\n"
        // After the last import, or at the top.
        let lines = source.components(separatedBy: "\n")
        if let last = lines.lastIndex(where: { $0.hasPrefix("import ") && ($0.hasSuffix(";") || $0.contains(" from ")) }) {
            var copy = lines
            copy.insert(String(line.dropLast()), at: last + 1)
            return copy.joined(separator: "\n")
        }
        return line + source
    }
}

/// Text that's hard to read on what's behind it, from the view tree: a color the
/// person can't see a problem in until they try the app ("the button is hard to read").
enum Contrast {
    struct RGBA: Equatable {
        var r, g, b, a: Double

        /// Over an opaque `base`.
        func over(_ base: RGBA) -> RGBA {
            RGBA(r: r * a + base.r * (1 - a), g: g * a + base.g * (1 - a), b: b * a + base.b * (1 - a), a: 1)
        }

        var luminance: Double {
            func channel(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
        }

        var hex: String { String(format: "#%02x%02x%02x", Int(r * 255), Int(g * 255), Int(b * 255)) }
    }

    static func ratio(_ a: RGBA, _ b: RGBA) -> Double {
        let (l1, l2) = (max(a.luminance, b.luminance), min(a.luminance, b.luminance))
        return (l1 + 0.05) / (l2 + 0.05)
    }

    /// "#2c2723", "#fff", "#ffffffd0", "white", "black", "white/70". Nil for anything
    /// else (named system colors, materials, "secondary"): those adapt, so they're left alone.
    static func parse(_ value: JSONValue?) -> RGBA? {
        guard case .string(let raw)? = value else { return nil }
        var text = raw.lowercased().trimmingCharacters(in: .whitespaces)
        var alpha = 1.0
        if let slash = text.firstIndex(of: "/"), let percent = Double(text[text.index(after: slash)...]) {
            alpha = percent / 100
            text = String(text[..<slash])
        }
        let color: RGBA?
        switch text {
        case "white": color = RGBA(r: 1, g: 1, b: 1, a: 1)
        case "black": color = RGBA(r: 0, g: 0, b: 0, a: 1)
        case "clear": color = RGBA(r: 0, g: 0, b: 0, a: 0)
        default:
            guard text.hasPrefix("#") else { return nil }
            var digits = String(text.dropFirst())
            if digits.count == 3 || digits.count == 4 { digits = digits.map { "\($0)\($0)" }.joined() }
            guard digits.count == 6 || digits.count == 8, let value = UInt64(digits, radix: 16) else { return nil }
            let has = digits.count == 8
            let v = has ? value : value << 8 | 0xff
            color = RGBA(r: Double(v >> 24 & 0xff) / 255, g: Double(v >> 16 & 0xff) / 255, b: Double(v >> 8 & 0xff) / 255, a: Double(v & 0xff) / 255)
        }
        return color.map { RGBA(r: $0.r, g: $0.g, b: $0.b, a: $0.a * alpha) }
    }

    /// Background colors a view sets: one, or a gradient's stops.
    static func backgrounds(_ props: [String: JSONValue], key: String) -> [RGBA]? {
        switch props[key] {
        case .string?: return parse(props[key]).map { [$0] }
        case .object(let o)?:
            if case .array(let stops)? = o["gradient"] {
                let colors = stops.compactMap { stop -> RGBA? in
                    if case .object(let s) = stop { return parse(s["color"]) }
                    return parse(stop)
                }
                return colors.count == stops.count && !colors.isEmpty ? colors : nil
            }
            return nil
        default: return nil
        }
    }

    /// Text views whose color is too close to what's behind them (contrast under 3:1),
    /// where both are known from the tree.
    static func problems(in tree: ViewTreeNode, limit: Int = 3) -> [String] {
        var out: [String] = []
        func visit(_ node: ViewTreeNode, fg: RGBA?, bg: [RGBA]?) {
            guard out.count < limit else { return }
            var fg = fg, bg = bg
            // Bordered buttons draw their own colors behind their label.
            if node.type == "Button", case .string(let style)? = node.props["buttonStyle"], style.hasPrefix("bordered") { return }
            if node.type == "Sheet" || node.type == "Alert" { fg = nil; bg = nil }
            if case .string(let scheme)? = node.props["colorScheme"], fg == nil {
                fg = scheme == "dark" ? RGBA(r: 1, g: 1, b: 1, a: 1) : scheme == "light" ? RGBA(r: 0, g: 0, b: 0, a: 1) : nil
            }
            if node.props["foregroundStyle"] != nil { fg = parse(node.props["foregroundStyle"]) }
            for key in ["listRowBackground", "background"] {
                guard node.props[key] != nil else { continue }
                if let colors = backgrounds(node.props, key: key) {
                    // See-through: over what's behind, if that's known; mostly clear: behind it shows.
                    let resolved: [RGBA]? = colors.allSatisfy({ $0.a >= 0.99 }) ? colors
                        : bg.map { base in colors.flatMap { c in base.map { c.over($0) } } }
                        ?? (colors.allSatisfy { $0.a < 0.35 } ? bg : nil)
                    bg = resolved
                } else {
                    bg = nil  // a material, an image or a system color: unknown
                }
            }
            if node.type == "Text", let text = node.text, !text.trimmingCharacters(in: .whitespaces).isEmpty,
               let fg, let bg, !bg.isEmpty {
                let shown = fg.a < 0.99 ? fg.over(bg[0]) : fg
                let worst = bg.map { ratio(fg.a < 0.99 ? fg.over($0) : fg, $0) }.min() ?? 21
                if worst < 3 {
                    out.append("Text #\(node.id) \"\(text.prefix(40))\" is \(shown.hex) on \(bg[0].hex) (contrast \(String(format: "%.1f", worst)):1; aim for 4.5:1)")
                }
            }
            for child in node.children { visit(child, fg: fg, bg: bg) }
        }
        visit(tree, fg: nil, bg: nil)
        return out
    }
}
