import SwiftUI

/// The create screen's four parts, in this order: the preview, the handle beside it, the
/// conversation and the message box. Narrow (a phone, a slim window), the preview is over the
/// conversation; with room (an iPad, a Mac), they're side by side, the conversation first.
/// One layout for both, so the gadget in the preview carries on when a window is resized.
struct CreateLayout: Layout {
    var wide: Bool
    /// Narrow: how much of the height the preview takes.
    var previewShare: CGFloat
    /// Wide: how wide the conversation is.
    var chatWidth: CGFloat

    static let narrowestChat: CGFloat = 300
    /// From this wide on, they're side by side (an iPad mini upright is 744).
    static let widthForTwo: CGFloat = 700

    /// The conversation leaves the preview at least 40% of the width.
    static func chatWidth(_ wanted: CGFloat, in width: CGFloat) -> CGFloat {
        min(max(narrowestChat, wanted), max(narrowestChat, width * 0.6))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 4 else { return }
        func place(_ index: Int, _ frame: CGRect) {
            subviews[index].place(at: frame.origin, anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
        let chatWidth = wide ? Self.chatWidth(chatWidth, in: bounds.width) : bounds.width
        let composer = subviews[3].sizeThatFits(ProposedViewSize(width: chatWidth, height: nil)).height
        let above = max(0, bounds.height - composer)
        place(3, CGRect(x: bounds.minX, y: bounds.maxY - composer, width: chatWidth, height: composer))
        if wide {
            // The handle is over the line where the two meet, so they touch.
            let handle = subviews[1].sizeThatFits(ProposedViewSize(width: nil, height: bounds.height)).width
            place(2, CGRect(x: bounds.minX, y: bounds.minY, width: chatWidth, height: above))
            place(1, CGRect(x: bounds.minX + chatWidth - handle / 2, y: bounds.minY, width: handle, height: bounds.height))
            place(0, CGRect(x: bounds.minX + chatWidth, y: bounds.minY, width: max(0, bounds.width - chatWidth), height: bounds.height))
        } else {
            let handle = subviews[1].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
            let preview = max(140, above * previewShare)
            place(0, CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: preview))
            place(1, CGRect(x: bounds.minX, y: bounds.minY + preview, width: bounds.width, height: handle))
            place(2, CGRect(x: bounds.minX, y: bounds.minY + preview + handle, width: bounds.width, height: max(0, above - preview - handle)))
        }
    }
}

/// What the preview is drawn as. A phone always shows its own screen; with more room, the
/// person picks (people they share a gadget with may have either).
enum PreviewDevice: String, CaseIterable, Identifiable {
    case phone = "iPhone", pad = "iPad"
    var id: String { rawValue }
    var symbol: String { self == .phone ? "iphone" : "ipad" }

    /// Its screen. An iPad is turned whichever way the room is.
    @MainActor func screen(in room: CGSize) -> CGSize {
        switch self {
        case .phone where Device.isPhone:
            let bounds = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.size ?? CGSize(width: 402, height: 874)
            return CGSize(width: min(bounds.width, bounds.height), height: max(bounds.width, bounds.height))
        case .phone: return CGSize(width: 402, height: 874)
        case .pad: return room.width > room.height ? CGSize(width: 1194, height: 834) : CGSize(width: 834, height: 1194)
        }
    }

    var statusBar: CGFloat { self == .phone ? 54 : 32 }
    var homeIndicator: CGFloat { self == .phone ? 30 : 20 }
    var corner: CGFloat { self == .phone ? 50 : 30 }
    var sizeClass: UserInterfaceSizeClass { self == .phone ? .compact : .regular }
}
