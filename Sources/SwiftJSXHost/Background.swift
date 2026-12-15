import Foundation
import SwiftJSX
import SwiftJSXCompiler

// A gadget's background work: fetch the news, check a price, tidy its data,
// while gadg.at isn't open. It asks how often in manifest.json and exports
// the handler from `main`:
//
//     // manifest.json: "background": { "minutes": 60 }
//     export const background = defineBackground(async () => {
//       const quote = await (await fetch("https://api.example.com/quote")).json();
//       collection("quote").put("today", quote);
//       return "Got today's quote";
//     });
//
// iOS decides when the app really wakes (BGAppRefreshTask: at most every 15
// minutes, often less, about 30 s each time), so the host runs the handlers
// that are due one after another, each with a short time limit, inside the
// same wake-up that draws widgets again.

/// How often a gadget wants its `background` handler run (`manifest.json` → `background`).
public struct BackgroundDeclaration: Codable, Sendable, Hashable {
    /// At most this often, in minutes (15 to 1440). iOS may wait longer.
    public var minutes: Int

    public init(minutes: Int = 60) { self.minutes = minutes }

    public static let minimum = 15, maximum = 1440

    static func problems(_ background: BackgroundDeclaration?) -> [String] {
        guard let background else { return [] }
        guard (minimum...maximum).contains(background.minutes) else {
            return ["background: minutes must be between \(minimum) and \(maximum) (iOS wakes apps at most every 15 minutes)"]
        }
        return []
    }
}

extension MiniApp {
    /// The file the host adds to run a gadget's background handler.
    public static let backgroundEntryFile = "__background.tsx"

    public func backgroundBuildFiles() -> [String: String] {
        var files = sources
        let main = "./" + manifest.main.replacingOccurrences(of: #"\.tsx?$"#, with: "", options: .regularExpression)
        let missing = "\(manifest.main) must export the background handler: export const background = defineBackground(async () => \"what it did\")"
        files[Self.backgroundEntryFile] = """
        import { render, Text } from "swiftjsx";
        import * as main from \(String(reflecting: main));
        const handler = (main as any).background;
        if (typeof handler !== "function") throw new Error(\(String(reflecting: missing)));
        (async () => {
          const result = await handler();
          const text = result === undefined || result === null ? "" : typeof result === "string" ? result : JSON.stringify(result);
          render(<Text {...({ actionResult: true } as any)}>{text}</Text>);
        })().catch((error) => setTimeout(() => { throw error; }));
        """
        return files
    }
}

@MainActor
public enum BackgroundRunner {
    /// iOS gives a background refresh about 30 s; each gadget gets at most this.
    public static let timeLimit: Duration = .seconds(8)

    /// Runs `app`'s background handler in its sandbox (its storage and
    /// network hosts) and returns what it said. Its storage is saved before
    /// this returns.
    public static func run(_ app: MiniApp, compiler: GuestCompiler, storage: HostStorage,
                           timeout: Duration = timeLimit) async throws -> String {
        guard app.manifest.background != nil else { throw ActionError.failed("\(app.manifest.name) has no background work") }
        let build = try await compiler.build(files: app.backgroundBuildFiles(), entry: MiniApp.backgroundEntryFile)
        guard let bundle = build.bundle else { throw ActionError.build(build.errors) }
        let policy = app.manifest.policy(storageDirectory: storage.dataDirectory(for: app))
        let tree: ViewTreeNode
        do {
            tree = try await JSXRuntime.renderHeadless(app: bundle, guest: policy, settle: .milliseconds(20), timeout: timeout)
        } catch {
            policy.flushStorage()
            throw ActionError.failed(String(describing: error))
        }
        policy.flushStorage()
        return tree.all(where: { $0.props["actionResult"] != nil }).first?.allText.joined() ?? ""
    }

    /// Gadgets whose handler is due at `now`, the longest-waiting first, given
    /// when each last ran (gadget id → date).
    public static func due(_ apps: [MiniApp], lastRun: [String: Date], now: Date = Date()) -> [MiniApp] {
        apps.compactMap { app -> (MiniApp, Date)? in
            guard let every = app.manifest.background?.minutes else { return nil }
            let last = lastRun[app.id] ?? .distantPast
            let next = last.addingTimeInterval(TimeInterval(every * 60))
            return next <= now ? (app, last) : nil
        }
        .sorted { $0.1 < $1.1 }
        .map(\.0)
    }

    /// When the next handler is due (nil: no gadget has background work).
    public static func nextDue(_ apps: [MiniApp], lastRun: [String: Date], now: Date = Date()) -> Date? {
        apps.compactMap { app -> Date? in
            guard let every = app.manifest.background?.minutes else { return nil }
            return max(now, (lastRun[app.id] ?? .distantPast).addingTimeInterval(TimeInterval(every * 60)))
        }.min()
    }
}
