import ActivityKit
import Foundation
import SwiftJSX

/// A gadget's Live Activity, as ActivityKit knows it. Compiled into the app
/// (which starts and updates them) and the widget extension (which draws them).
struct GadgetActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// The drawing (`LiveActivityContent`), compressed to fit ActivityKit's 4 KB.
        var packed: Data
        /// The props it was drawn from, so the gadget can list its activities.
        var props: String
    }

    var appID: String
    /// Which of the gadget's activities ("timer").
    var activity: String
    var appName: String
    var symbol: String
    var color: String?
}
