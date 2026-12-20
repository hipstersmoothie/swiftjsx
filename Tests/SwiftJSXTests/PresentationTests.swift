import Testing
@testable import SwiftJSX

/// Mistakes that are easy to make and shouldn't matter (from building Dinner Party in
/// the create chat).
@MainActor
struct PresentationTests {
    /// A `<Sheet>` written inside a List's Section is presented by the List: a Section
    /// can't present it itself, and it used to never show ("I'll bring something" did nothing).
    @Test func aSheetInASectionIsPresentedByItsList() {
        let list = Node(id: 1, type: "List")
        let section = Node(id: 2, type: "Section")
        let row = Node(id: 3, type: "Text")
        let sheet = Node(id: 4, type: "Sheet")
        let own = Node(id: 5, type: "Alert")
        section.children = [row, sheet]
        list.children = [section, own]
        #expect(list.presentations.map(\.id) == [4, 5])
        #expect(section.children.filter { !$0.isAttachment }.map(\.id) == [3], "not a row")

        // Outside a List, the Section's parent takes it on.
        let stack = Node(id: 6, type: "VStack")
        stack.children = [section]
        stack.updateDecorated()
        #expect(stack.decorated)
    }

    /// A Button that draws no chrome of its own gets its padding and background in its
    /// label, so all of it is pressable (they used to answer only on the text).
    @Test func aPlainButtonsBoxIsItsLabel() {
        func button(_ props: [String: Any]) -> Node { Node(id: 1, type: "Button", props: props) }
        #expect(BoxModifier.inLabel(button(["buttonStyle": "plain", "padding": 14, "background": "#231f1c"])))
        #expect(BoxModifier.inLabel(button(["padding": 14])))
        #expect(BoxModifier.inLabel(button(["buttonStyle": "borderless"])))
        #expect(!BoxModifier.inLabel(button(["buttonStyle": "borderedProminent", "padding": 14])))
        #expect(!BoxModifier.inLabel(button(["buttonStyle": "bordered"])))
        #expect(!BoxModifier.inLabel(button(["pressedBackground": "gray"])), "drawn behind the label")
        #expect(!BoxModifier.inLabel(Node(id: 2, type: "VStack", props: ["padding": 14])))
    }
}
