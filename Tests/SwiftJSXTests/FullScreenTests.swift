import Foundation
import Testing
@testable import SwiftJSX
import SwiftJSXAgent
import SwiftJSXCompiler
import SwiftJSXHost

/// Full screen: a gadget asks with `useFullScreen()` and the host decides; a manifest
/// says it opens full screen; the agent can set that.
@MainActor
@Suite(.serialized) struct FullScreenTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXFullScreen-\(UUID().uuidString)")

    @Test func theManifestSaysWhetherItOpensFullScreen() throws {
        let game = try JSONDecoder().decode(MiniAppManifest.self, from: Data(#"{"id": "dev.test.game", "name": "Game", "fullScreen": true}"#.utf8))
        #expect(game.fullScreen)
        #expect(try JSONDecoder().decode(MiniAppManifest.self, from: JSONEncoder().encode(game)).fullScreen)

        let list = try JSONDecoder().decode(MiniAppManifest.self, from: Data(#"{"id": "dev.test.list", "name": "List"}"#.utf8))
        #expect(!list.fullScreen)
        // Left out when it's off, like the manifest's other optional parts.
        #expect(!String(decoding: try JSONEncoder().encode(list), as: UTF8.self).contains("fullScreen"))
    }

    @Test func aGadgetAsksAndTheHostDecides() async throws {
        let source = """
        import { VStack, Text, Button, useFullScreen } from "swiftjsx";
        export default function App() {
          const [fullScreen, setFullScreen] = useFullScreen();
          return (
            <VStack>
              <Text>{fullScreen ? "full" : "framed"}</Text>
              <Button title="Toggle" onPress={async () => { const now = await setFullScreen(!fullScreen); console.log(`answer ${now}`); }} />
            </VStack>
          );
        }
        """
        let app = MiniApp(manifest: MiniAppManifest(id: "dev.test.fullscreen", name: "Full"), sources: ["App.tsx": source])
        let running = try await RunningMiniApp.launch(app, compiler: GuestCompiler(), storage: HostStorage(root: root), fullScreen: true)
        defer { running.close() }
        let runtime = running.runtime

        // Opened full screen: its first render already knows.
        #expect(await eventually { runtime.texts().contains("full") }, "\(runtime.texts())")
        #expect(!runtime.texts().contains("framed"))

        // No host answering: asking changes nothing, and it hears where it is.
        runtime.press("Toggle")
        #expect(await eventually { runtime.logs.contains { $0.message == "answer true" } }, "\(runtime.logs)")
        #expect(runtime.isFullScreen)

        // A host that goes along with it.
        var asked: [Bool] = []
        runtime.onFullScreenRequest = { on in
            asked.append(on)
            runtime.setFullScreen(on)
        }
        runtime.press("Toggle")
        #expect(await eventually { runtime.texts().contains("framed") }, "\(runtime.texts())")
        #expect(asked == [false])
        #expect(await eventually { runtime.logs.contains { $0.message == "answer false" } }, "\(runtime.logs)")

        // The person goes full screen from the host: the gadget re-renders.
        runtime.setFullScreen(true)
        #expect(await eventually { runtime.texts().contains("full") }, "\(runtime.texts())")
    }

    @Test func theAgentSetsIt() async throws {
        let session = EditSession(app: .blank(id: "local.fullscreen"), storage: HostStorage(root: root))
        _ = await session.start()
        defer { session.close() }
        let provider = ScriptedProvider([
            calls([("set_manifest", ["full_screen": true])]),
            done("It opens full screen now."),
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        #expect(await agent.send("make it full screen") == .finished)
        #expect(session.app.manifest.fullScreen)
    }
}
