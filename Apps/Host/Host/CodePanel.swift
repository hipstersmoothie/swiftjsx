import SwiftJSXHost
import SwiftUI
import UIKit

/// Problems, the view tree and the files. On a phone, a sheet behind the gadget's name (like a
/// contact's details in Messages); with room, a pane beside the gadget, the code first.
struct DetailPanel: View {
    let session: EditSession
    let title: String
    @Binding var detail: CreateView.Detail
    /// A pane: files are tabs over the code, and there's nothing to dismiss.
    var isPane = false
    let done: () -> Void
    @State private var file: String?
    @State private var tree = ""
    @State private var screenshot: UIImage?
    @State private var copied = false

    var body: some View {
        Group {
            if isPane { pane } else { sheet }
        }
        .fontDesign(.rounded)
        .tint(Brand.accent)
        .sheet(isPresented: Binding { screenshot != nil } set: { if !$0 { screenshot = nil } }) {
            if let screenshot {
                Image(uiImage: screenshot).resizable().scaledToFit().padding().presentationDetents([.large])
            }
        }
    }

    private var pane: some View {
        VStack(spacing: 0) {
            Segments(options: [
                .init(value: .files, title: "Files"),
                .init(value: .problems, title: "Problems", badge: session.problems.count),
                .init(value: .tree, title: "View Tree"),
            ], selection: $detail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            switch detail {
            case .problems: problems
            case .tree: viewTree
            case .files: fileTabs
            }
        }
        .background(Brand.card.ignoresSafeArea())
    }

    private var sheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Panel", selection: $detail) {
                    ForEach(CreateView.Detail.allCases) { detail in
                        Text(detail == .problems && !session.problems.isEmpty ? "Problems (\(session.problems.count))" : detail.rawValue).tag(detail)
                    }
                }
                .pickerStyle(.segmented)
                .padding()
                switch detail {
                case .problems: problems
                case .tree: viewTree
                case .files: fileList
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) }
            }
        }
    }

    // MARK: Files

    /// The app's own first, then the rest by name.
    private var paths: [String] {
        session.app.sources.keys.sorted { ($0 == "App.tsx" ? 0 : 1, $0) < ($1 == "App.tsx" ? 0 : 1, $1) }
    }

    @ViewBuilder private var fileTabs: some View {
        let paths = paths
        // The one picked may have been deleted since.
        let shown = file.flatMap { paths.contains($0) ? $0 : nil } ?? paths.first
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(paths, id: \.self) { path in
                        let on = path == shown
                        Button { file = path } label: {
                            Text(path)
                                .font(.system(size: 12, weight: on ? .semibold : .regular, design: .monospaced))
                                .foregroundStyle(on ? Brand.ink : Brand.muted)
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .overlay(alignment: .bottom) { if on { Rectangle().fill(Brand.pink).frame(height: 3) } }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.leading, 6)
            }
            Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                UIPasteboard.general.string = shown.flatMap { session.app.sources[$0] }
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(ToolButtonStyle())
            .help("Copy this file")
            .padding(.trailing, 8)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Brand.ink.opacity(0.15)).frame(height: 1) }
        if let shown {
            CodeView(path: shown, code: session.app.sources[shown] ?? "")
                .ignoresSafeArea(.container, edges: .bottom)
        } else {
            Spacer()
        }
    }

    private var fileList: some View {
        List(paths, id: \.self) { path in
            NavigationLink {
                CodeView(path: path, code: session.app.sources[path] ?? "")
                    .ignoresSafeArea(.container, edges: .bottom)
                    .navigationTitle(path)
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                LabeledContent(path, value: "\(session.app.sources[path]!.split(separator: "\n", omittingEmptySubsequences: false).count) lines")
            }
        }
        .listStyle(.plain)
    }

    // MARK: Problems and the view tree

    private var problems: some View {
        Group {
            if session.problems.isEmpty {
                ContentUnavailableView("No problems", systemImage: "checkmark.circle", description: Text("Your gadget works."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(session.problems.enumerated()), id: \.offset) { _, problem in
                            Text(problem)
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// What the agent's tools will see: the view tree as text, and a screenshot.
    private var viewTree: some View {
        VStack(spacing: 6) {
            HStack {
                Button("Refresh", systemImage: "arrow.clockwise") { captureTree() }
                Spacer()
                Button("Screenshot", systemImage: "camera") { screenshot = session.runtime?.screenshot().flatMap(UIImage.init(data:)) }
            }
            .font(.footnote)
            .padding(.horizontal)
            ScrollView([.vertical, .horizontal]) {
                Text(tree.isEmpty ? "Tap Refresh." : tree)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
            }
            .defaultScrollAnchor(.topLeading)
        }
        .onAppear { captureTree() }
    }

    private func captureTree() {
        tree = session.runtime?.viewTree().outline() ?? ""
    }
}

// MARK: Code

/// A file to read: colored, with line numbers, long lines wrapped under their own indent.
/// It can be selected across lines, copied and searched (⌘F).
struct CodeView: UIViewRepresentable {
    let path: String
    let code: String

    func makeUIView(context: Context) -> CodeTextView { CodeTextView() }

    func updateUIView(_ view: CodeTextView, context: Context) { view.show(code, path: path) }
}

final class CodeTextView: UITextView {
    private let gutter = Gutter()
    /// Where each line starts, in UTF-16.
    private var starts = [0]
    private var path: String?
    private var code: String?

    init() {
        // TextKit 1, for the line numbers: it says where each line of the text ended up.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isFindInteractionEnabled = true
        alwaysBounceVertical = true
        backgroundColor = .clear
        accessibilityIdentifier = "code"
        textContainerInset = UIEdgeInsets(top: 12, left: Gutter.width, bottom: 24, right: 10)
        gutter.isUserInteractionEnabled = false
        gutter.backgroundColor = .clear
        gutter.contentMode = .redraw
        gutter.text = self
        addSubview(gutter)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: CodeTextView, _: UITraitCollection) in view.gutter.setNeedsDisplay() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ code: String, path: String) {
        guard code != self.code || path != self.path else { return }
        // The same file, edited: stay where the person was reading.
        let offset = path == self.path ? contentOffset : .zero
        self.code = code
        self.path = path
        attributedText = CodeColors.color(code)
        let text = code as NSString
        starts = [0]
        var from = 0
        while from < text.length {
            let newline = text.range(of: "\n", range: NSRange(location: from, length: text.length - from))
            guard newline.location != NSNotFound else { break }
            from = newline.upperBound
            starts.append(from)
        }
        layoutIfNeeded()
        contentOffset = CGPoint(x: 0, y: max(0, min(offset.y, contentSize.height - bounds.height)))
        gutter.setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Only as big as what's on screen, and moved along as it scrolls.
        gutter.frame = CGRect(x: 0, y: contentOffset.y, width: Gutter.width, height: bounds.height)
        gutter.setNeedsDisplay()
    }

    /// The line numbers beside the lines on screen.
    private final class Gutter: UIView {
        static let width: CGFloat = 46
        weak var text: CodeTextView?

        override func draw(_ rect: CGRect) {
            guard let text else { return }
            let layout = text.layoutManager, length = text.textStorage.length
            let top = text.textContainerInset.top - text.contentOffset.y
            let seen = CGRect(x: 0, y: -top, width: text.bounds.width, height: bounds.height)
            let characters = layout.characterRange(forGlyphRange: layout.glyphRange(forBoundingRect: seen, in: text.textContainer), actualGlyphRange: nil)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
                .foregroundColor: UIColor(Brand.muted).withAlphaComponent(0.75),
            ]
            var line = max(0, (text.starts.firstIndex { $0 > characters.location } ?? text.starts.count) - 1)
            while line < text.starts.count, text.starts[line] <= characters.upperBound {
                let start = text.starts[line]
                let place = start < length ? layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: start), effectiveRange: nil)
                    : layout.extraLineFragmentRect
                let number = "\(line + 1)" as NSString
                let size = number.size(withAttributes: attributes)
                if place.height > 0 {
                    // On the first of its lines, when it wraps.
                    number.draw(at: CGPoint(x: Self.width - 10 - size.width, y: top + place.minY + (place.height - size.height) / 2), withAttributes: attributes)
                }
                line += 1
            }
        }
    }
}

/// TypeScript and JSX in color, by pattern: near enough to read by, not a parser.
enum CodeColors {
    private static let pattern = try! NSRegularExpression(pattern: [
        #"(//[^\n]*|/\*[\s\S]*?\*/)"#,
        // An apostrophe in a word ("don't") starts no string.
        #"(`(?:[^`\\]|\\[\s\S])*`|"(?:[^"\\\n]|\\.)*"|(?<![A-Za-z0-9])'(?:[^'\\\n]|\\.)*')"#,
        #"((?<=<|</)[A-Za-z][\w.]*)"#,
        #"\b(import|from|export|default|const|let|var|function|return|if|else|for|while|of|in|new|async|await|type|interface|as|null|undefined|true|false|typeof|switch|case|break|continue|throw|try|catch|finally|void|class|extends|this)\b"#,
        #"(\b\d[\d_]*(?:\.\d+)?\b)"#,
    ].joined(separator: "|"))

    /// Comments, strings, tags, keywords, numbers: each readable as small text on a card.
    private static let colors = [
        Color(light: 0x6F6880, dark: 0x9C94AE), Color(light: 0x1B7F3B, dark: 0x7FDC9B), Color(light: 0x2359C4, dark: 0x8FB6FF),
        Color(light: 0xCF2A63, dark: 0xFF85A8), Color(light: 0xA85400, dark: 0xFFB85C),
    ].map { UIColor($0) }

    @MainActor static func color(_ code: String) -> NSAttributedString {
        let font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedSystemFont(ofSize: 12, weight: .regular))
        let text = NSMutableAttributedString(string: code, attributes: [.font: font, .foregroundColor: UIColor(Brand.ink)])
        let string = code as NSString
        for match in pattern.matches(in: code, range: NSRange(location: 0, length: string.length)) {
            for (group, color) in colors.enumerated() where match.range(at: group + 1).location != NSNotFound {
                text.addAttribute(.foregroundColor, value: color, range: match.range(at: group + 1))
            }
        }
        // A wrapped line goes on two characters in from where it began.
        let character = ("0" as NSString).size(withAttributes: [.font: font]).width
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: .byLines) { line, _, enclosing, _ in
            let indent = line?.prefix { $0 == " " }.count ?? 0
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            style.headIndent = CGFloat(min(indent, 24) + 2) * character
            text.addAttribute(.paragraphStyle, value: style, range: enclosing)
        }
        return text
    }
}
