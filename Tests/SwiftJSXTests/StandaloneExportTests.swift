import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler
@testable import SwiftJSXHost

/// Leaving gadg.at: a gadget as an Xcode project (`StandaloneExport`). Building the projects is
/// scripts/check-standalone.sh, which has these tests write them (`GADGAT_EXPORT_TO`).
@Suite struct StandaloneExportTests {
    static let look = StandaloneExport.Look(iconPNG: icon(), color: "#0284C7")

    private static func icon() -> Data {
        let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.01, green: 0.52, blue: 0.78, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    private func export(_ app: MiniApp, data: URL? = nil) -> StandaloneExport {
        StandaloneExport(app: app, look: Self.look, engine: .revision(String(repeating: "a", count: 40)), data: data)
    }

    private func temporary() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("standalone-\(UUID().uuidString)")
    }

    private func text(_ files: [String: Data], _ path: String) throws -> String {
        String(decoding: try #require(files[path], "no \(path)"), as: UTF8.self)
    }

    @Test func everyMiniAppExportsAProjectXcodeCanRead() throws {
        for (name, app) in try MiniAppTests.all() + [("everything", Self.everything)] {
            let export = export(app)
            let files = try export.files()
            let project = try text(files, "\(export.projectName).xcodeproj/project.pbxproj")
            // The format is an old-style property list; every id it names is an object in it.
            let plist = try #require(try PropertyListSerialization.propertyList(from: Data(project.utf8), format: nil) as? [String: Any], "\(name)")
            let objects = try #require(plist["objects"] as? [String: [String: Any]])
            var ids: Set<String> = []
            func collect(_ value: Any) {
                if let string = value as? String, string.count == 24, string.allSatisfy({ $0.isHexDigit && !$0.isLowercase }) { ids.insert(string) }
                if let list = value as? [Any] { list.forEach(collect) }
                if let object = value as? [String: Any] { object.values.forEach(collect) }
            }
            collect(plist["rootObject"]!)
            objects.values.forEach { collect($0) }
            #expect(ids == Set(objects.keys), "\(name)")
            // …and every file it names is there.
            for object in objects.values where object["isa"] as? String == "PBXFileReference" && object["sourceTree"] as? String == "<group>" {
                let path = object["path"] as! String
                #expect(path == "Gadget" || files.keys.contains { $0 == path || $0.hasPrefix(path + "/") }, "\(name): \(path)")
            }
            for (path, data) in files where !path.hasSuffix(".png") {
                let unfilled = String(decoding: data, as: UTF8.self).range(of: "__[A-Z]+__", options: .regularExpression)
                #expect(unfilled == nil, "\(name): \(path) has a blank left in it")
            }
        }
    }

    @Test func whatTheManifestDeclaresIsInTheProject() throws {
        let water = try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent("water"))
        let files = try export(water).files()
        #expect(try text(files, "App/Actions.swift").contains(#"phrases: ["Add a Glass in \(.applicationName)"]"#))
        let widgets = try text(files, "Widgets/Widgets.swift")
        #expect(widgets.contains("struct Widget_today: Widget"))
        #expect(widgets.contains(".supportedFamilies([.systemMedium])"))
        #expect(widgets.contains("StandaloneLiveActivity()"))
        let plist = try #require(files["Support/App-Info.plist"])
        let info = try #require(try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
        #expect(info["CFBundleDisplayName"] as? String == "Water")
        #expect(info["NSSupportsLiveActivities"] as? Bool == true)
        #expect(info["UIBackgroundModes"] as? [String] == ["fetch"])
        #expect(info["NSCameraUsageDescription"] as? String == "Water doesn't use this.")

        // Nothing for the system to show: one target, and nothing to set up but a team.
        let plain = MiniApp(manifest: MiniAppManifest(id: "local.plain-1", name: "Plain"), sources: ["App.tsx": "export default () => null"])
        let small = try export(plain).files()
        #expect(small["Widgets/Widgets.swift"] == nil && small["Support/App.entitlements"] == nil && small["App/Actions.swift"] == nil)
    }

    @Test func namesAreSafeInFilesAndCode() throws {
        func named(_ name: String) -> StandaloneExport { export(MiniApp(manifest: MiniAppManifest(id: "local.x-1", name: name), sources: [:])) }
        #expect(named("Mia's Quiz! 🎉").projectName == "Mia-s-Quiz")
        #expect(named("Café Años").projectName == "Cafe-Anos")
        #expect(named("水").projectName == "Gadget")
        #expect(named("../../etc").projectName == "etc")
        #expect(named("Water").bundleID == named("Water").bundleID)
        #expect(named("Water").bundleID.range(of: #"^my\.water\.app-[0-9a-f]{8}$"#, options: .regularExpression) != nil)

        var manifest = MiniAppManifest(id: "local.x-1", name: #"Say "hi" \(now)"#)
        manifest.actions = [ActionDeclaration(id: "go", title: #"Say "hi" \(now)"#)]
        let swift = try text(try export(MiniApp(manifest: manifest, sources: [:])).files(), "App/Actions.swift")
        #expect(swift.contains(#"= "Say \"hi\" \\(now)""#))
        #expect(swift.contains(#"["Say \"hi\" \\(now) in \(.applicationName)"]"#))
    }

    @Test func dataComesAlongOnlyWhenAskedFor() throws {
        let water = try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent("water"))
        let parent = temporary(), storage = HostStorage(root: temporary())
        defer { for url in [parent, storage.root] { try? FileManager.default.removeItem(at: url) } }
        let folder = storage.dataDirectory(for: water)
        _ = water.manifest.policy(storageDirectory: folder)
        let store = GadgetDataStore.at(folder)
        try store.put("day", id: "2026-12-14", value: ["glasses": 5])
        store.setSyncTarget(space: "ats://did:plc:me/at.gadg.space/water", did: "did:plc:me")

        let without = try export(water).write(into: parent)
        #expect(!FileManager.default.fileExists(atPath: without.appendingPathComponent("MyData").path))

        let root = try export(water, data: folder).write(into: parent)
        let kept = try String(contentsOf: root.appendingPathComponent("MyData/gadget-data.json"), encoding: .utf8)
        #expect(kept.contains("2026-12-14") && !kept.contains("did:plc:me"))
        let records = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Records.json"))) as? [String: [[String: Any]]])
        #expect((records["day"]?.first?["value"] as? [String: Any])?["glasses"] as? Int == 5)
        // Release builds, which other people get, leave it out.
        let project = try String(contentsOf: root.appendingPathComponent("Water.xcodeproj/project.pbxproj"), encoding: .utf8)
        #expect(project.components(separatedBy: #""EXCLUDED_SOURCE_FILE_NAMES" = "MyData""#).count == 2)
        // The gadget opens from the project as it did from the library.
        #expect(try MiniApp.load(from: root.appendingPathComponent("Gadget")) == water)
        // The copy in the app reads as the gadget's own.
        #expect(GadgetDataStore.at(root.appendingPathComponent("MyData")).items("day").map(\.id) == ["2026-12-14"])
    }

    @Test func zipsForTheShareSheet() throws {
        let parent = temporary()
        defer { try? FileManager.default.removeItem(at: parent) }
        let water = try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent("water"))
        let zip = try export(water).zip(into: parent)
        #expect(zip.lastPathComponent == "Water.zip")
        #expect(try Data(contentsOf: zip).prefix(2) == Data("PK".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path) == ["Water.zip"])
    }

    @Test func saysWhatItLeavesBehind() throws {
        func titles(_ name: String) throws -> [String] {
            StandaloneExport.leavesBehind(try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent(name))).map(\.title)
        }
        // (It has `useGrouping`, which isn't `useGroup`.)
        #expect(try titles("calculator") == [])
        #expect(try titles("water") == ["Syncing"])
        #expect(try titles("oddoneout").contains("Playing together"))
    }

    /// Every kind of declaration, as many as a manifest may have, with awkward names: does the
    /// Swift written for them compile?
    static let everything: MiniApp = {
        var manifest = MiniAppManifest(id: "local.everything-1", name: #"Every "Thing" & 100%"#, permissions: GuestCapability.allCases)
        manifest.widgets = (1...8).map { WidgetDeclaration(id: "w\($0)", title: #"Widget "\#($0)""#, families: WidgetDeclaration.familyNames) }
        manifest.toggles = (1...8).map { ToggleDeclaration(id: "t\($0)", title: "Toggle \($0)") }
        manifest.actions = [ActionDeclaration(id: "say", title: #"Say "hi" \(now)"#, description: "Says it", input: .init(title: "What")),
                            ActionDeclaration(id: "count", title: "Count", input: .init(title: "How many", type: "number"))]
            + (1...14).map { ActionDeclaration(id: "a\($0)", title: "Do \($0)") }
        manifest.liveActivities = [LiveActivityDeclaration(id: "timer", title: "Timer")]
        manifest.background = BackgroundDeclaration(minutes: 60)
        return MiniApp(manifest: manifest, sources: ["App.tsx": #"import { Text } from "swiftjsx"; export default () => <Text>Hi</Text>;"#])
    }()

    /// scripts/check-standalone.sh: `GADGAT_EXPORT_TO=<folder> GADGAT_EXPORT=water,habits`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GADGAT_EXPORT_TO"] != nil))
    func writeProjectsToBuild() throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: environment["GADGAT_EXPORT_TO"]!)
        for name in (environment["GADGAT_EXPORT"] ?? "water").split(separator: ",") {
            let app = name == "everything" ? Self.everything : try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent(String(name)))
            let data = environment["GADGAT_EXPORT_DATA"].map { URL(fileURLWithPath: $0) }
            try StandaloneExport(app: app, look: Self.look, engine: .local(GuestCompilerTests.repo.path), data: data).write(into: folder)
        }
    }
}
