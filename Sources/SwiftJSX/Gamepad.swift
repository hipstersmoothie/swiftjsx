import Foundation
import GameController
import SwiftUI

// Game input: `useGamepad()` is one shared value a game reads every frame
// (`pad.value.x`, `pad.value.a`), fed by whichever controls the person has:
// the on-screen `<VirtualPad>` (a d-pad or joystick and buttons), a hardware
// keyboard (arrows / WASD, space, X, return) and game controllers. Written on
// the main thread, so a game loop sees a press in the same frame.

/// Where the buttons and sticks are now, merged from every source.
struct GamepadState: Equatable {
    var x: Double = 0, y: Double = 0
    var aimX: Double = 0, aimY: Double = 0
    var aiming = false
    var a = false, b = false, start = false
    var source: String?

    var dictionary: [String: Any] {
        ["x": x, "y": y, "aimX": aimX, "aimY": aimY, "aiming": aiming, "a": a, "b": b, "start": start, "source": source ?? NSNull()]
    }

    nonisolated(unsafe) static let buttons: [(String, KeyPath<GamepadState, Bool>)] = [("a", \.a), ("b", \.b), ("start", \.start)]
}

/// One runtime's game input: sources in, shared values and press events out.
@MainActor
final class GamepadHub {
    /// Shared values (`useGamepad`) to write the state into.
    private var targets: Set<Int> = []
    /// Each source's own state ("touch", "keyboard", "controller").
    private var sources: [String: GamepadState] = [:]
    private(set) var state = GamepadState()
    /// Writes a shared value (WorkletRuntime.stream); `final` sends it to JS now.
    var push: ((Int, [String: Any], Bool) -> Void)?
    /// A button went down: JS `onPress` listeners.
    var pressed: ((String) -> Void)?
    private var keys: Set<GCKeyCode> = []
    private var observers: [NSObjectProtocol] = []

    func start(_ id: Int) {
        targets.insert(id)
        push?(id, state.dictionary, true)
        if observers.isEmpty { connect() }
    }

    func stop(_ id: Int) {
        targets.remove(id)
    }

    func close() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = nil
        for controller in GCController.controllers() { controller.extendedGamepad?.valueChangedHandler = nil }
        targets = []
    }

    /// A source's new state; merged and written out if anything changed.
    func update(_ source: String, _ change: (inout GamepadState) -> Void) {
        var s = sources[source] ?? GamepadState()
        change(&s)
        sources[source] = s
        var merged = GamepadState()
        for (name, part) in sources {
            merged.x += part.x; merged.y += part.y
            if part.aiming { merged.aimX = part.aimX; merged.aimY = part.aimY; merged.aiming = true }
            merged.a = merged.a || part.a; merged.b = merged.b || part.b; merged.start = merged.start || part.start
            if part != GamepadState() { merged.source = name }
        }
        merged.x = max(-1, min(1, merged.x)); merged.y = max(-1, min(1, merged.y))
        merged.source = merged.source ?? state.source
        guard merged != state else { return }
        let before = state
        state = merged
        let buttonChanged = GamepadState.buttons.contains { before[keyPath: $0.1] != merged[keyPath: $0.1] }
        for id in targets { push?(id, merged.dictionary, buttonChanged) }
        for (name, path) in GamepadState.buttons where merged[keyPath: path] && !before[keyPath: path] { pressed?(name) }
    }

    // MARK: Keyboards and controllers

    private func connect() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attachKeyboard() }
        })
        observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { GCController.controllers().forEach { self?.attach($0) } }
        })
        observers.append(center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update("controller") { $0 = GamepadState() } }
        })
        attachKeyboard()
        GCController.controllers().forEach(attach)
    }

    private func attachKeyboard() {
        GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = { [weak self] _, _, key, down in
            MainActor.assumeIsolated { self?.key(key, down) }
        }
    }

    private func key(_ code: GCKeyCode, _ down: Bool) {
        if down { keys.insert(code) } else { keys.remove(code) }
        func any(_ codes: [GCKeyCode]) -> Bool { codes.contains(where: keys.contains) }
        update("keyboard") { s in
            s.x = (any([.rightArrow, .keyD]) ? 1 : 0) - (any([.leftArrow, .keyA]) ? 1 : 0)
            s.y = (any([.downArrow, .keyS]) ? 1 : 0) - (any([.upArrow, .keyW]) ? 1 : 0)
            if s.x != 0 && s.y != 0 { s.x *= 0.7071; s.y *= 0.7071 }
            s.a = any([.spacebar, .keyZ, .keyJ])
            s.b = any([.keyX, .keyK, .leftShift, .rightShift])
            s.start = any([.returnOrEnter, .escape, .keyP])
        }
    }

    private func attach(_ controller: GCController) {
        controller.extendedGamepad?.valueChangedHandler = { [weak self] pad, _ in
            let x = Double(pad.leftThumbstick.xAxis.value) + Double(pad.dpad.xAxis.value)
            let y = -Double(pad.leftThumbstick.yAxis.value) - Double(pad.dpad.yAxis.value)
            let aimX = Double(pad.rightThumbstick.xAxis.value), aimY = -Double(pad.rightThumbstick.yAxis.value)
            let a = pad.buttonA.isPressed || pad.rightTrigger.isPressed
            let b = pad.buttonB.isPressed || pad.buttonX.isPressed
            let start = pad.buttonMenu.isPressed
            MainActor.assumeIsolated {
                self?.update("controller") { s in
                    // A little dead zone, so a resting stick doesn't drift.
                    s.x = abs(x) < 0.15 ? 0 : x; s.y = abs(y) < 0.15 ? 0 : y
                    s.aiming = hypot(aimX, aimY) > 0.25
                    s.aimX = s.aiming ? aimX : 0; s.aimY = s.aiming ? aimY : 0
                    s.a = a; s.b = b; s.start = start
                }
            }
        }
    }
}

// MARK: <VirtualPad>

/// On-screen controls that feed `useGamepad()`: a d-pad or a floating
/// joystick on the left, and buttons (or an aiming stick) on the right. It
/// fills the space it's given and only the controls catch touches.
struct VirtualPadHost: View {
    let node: Node
    @Environment(\.jsxRuntime) private var runtime

    var body: some View {
        let layout = node.string("layout") ?? "dpad"
        let buttons = (node.prop("buttons") as? [Any])?.compactMap { $0 as? String } ?? (layout == "twinstick" ? [] : ["a", "b"])
        let look = PadLook(node)
        HStack(alignment: .bottom) {
            if layout == "joystick" || layout == "twinstick" {
                Joystick(look: look, size: look.size) { x, y, active in
                    runtime?.gamepad.update("touch") { $0.x = x; $0.y = y }
                    _ = active
                }
            } else if layout != "buttons" {
                DPad(look: look, size: look.size) { x, y in runtime?.gamepad.update("touch") { $0.x = x; $0.y = y } }
            }
            Spacer(minLength: 0)
            if layout == "twinstick" {
                Joystick(look: look, size: look.size) { x, y, active in
                    runtime?.gamepad.update("touch") { $0.aimX = x; $0.aimY = y; $0.aiming = active }
                }
            } else {
                PadButtons(names: buttons, look: look, labels: node.dict("labels") ?? [:]) { name, down in
                    runtime?.gamepad.update("touch") { s in
                        switch name {
                        case "b": s.b = down
                        case "start": s.start = down
                        default: s.a = down
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .onDisappear { runtime?.gamepad.update("touch") { $0 = GamepadState() } }
    }
}

/// How the controls look: `color` (the controls), `accent` (pressed and the
/// A button), `look` "glass" (default), "pixel" (square, flat), "neon" (outlines that glow).
struct PadLook {
    var color: Color
    var accent: Color
    var style: String
    var size: CGFloat
    var opacity: Double

    @MainActor init(_ node: Node) {
        style = node.string("look") ?? "glass"
        color = colorValue(node.prop("color")) ?? (style == "neon" ? .cyan : .white)
        accent = colorValue(node.prop("accent")) ?? (style == "neon" ? .pink : style == "pixel" ? .red : .white)
        size = node.cgFloat("size") ?? 128
        opacity = node.double("opacity") ?? 1
    }

    @ViewBuilder
    func surface<S: Shape>(_ shape: S, pressed: Bool, tint: Color? = nil) -> some View {
        let tint = tint ?? color
        switch style {
        case "pixel":
            shape.fill(pressed ? accent : tint.opacity(0.85))
                .overlay(shape.stroke(Color.black, lineWidth: 3))
                .shadow(color: .black.opacity(pressed ? 0 : 0.6), radius: 0, x: 0, y: pressed ? 0 : 4)
                .offset(y: pressed ? 4 : 0)
        case "neon":
            shape.fill(tint.opacity(pressed ? 0.35 : 0.08))
                .overlay(shape.stroke(tint, lineWidth: 2))
                .shadow(color: tint.opacity(0.9), radius: pressed ? 14 : 6)
        default:
            shape.fill(.ultraThinMaterial)
                .overlay(shape.fill(tint.opacity(pressed ? 0.45 : 0.12)))
                .overlay(shape.stroke(tint.opacity(0.55), lineWidth: 1.5))
                .environment(\.colorScheme, .dark)
        }
    }
}

private struct DPad: View {
    let look: PadLook
    let size: CGFloat
    let changed: (Double, Double) -> Void
    @State private var direction = CGPoint.zero

    var body: some View {
        let arm = size / 3
        ZStack {
            look.surface(Cross(arm: arm), pressed: false)
            ForEach(0..<4) { i in
                let d = [CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 0)][i]
                let on = (d.x != 0 && d.x == direction.x) || (d.y != 0 && d.y == direction.y)
                Image(systemName: "arrowtriangle.\(["up", "right", "down", "left"][i]).fill")
                    .font(.system(size: arm * 0.38, weight: .bold))
                    .foregroundStyle(on ? look.accent : look.color.opacity(0.75))
                    .offset(x: d.x * arm, y: d.y * arm)
            }
        }
        .frame(width: size, height: size)
        .opacity(look.opacity)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                let dx = value.location.x - size / 2, dy = value.location.y - size / 2
                let dead = size * 0.12
                // 8 directions: each axis on when the finger is far enough along it.
                let next = CGPoint(x: abs(dx) > dead && abs(dx) > abs(dy) * 0.45 ? (dx > 0 ? 1 : -1) : 0,
                                   y: abs(dy) > dead && abs(dy) > abs(dx) * 0.45 ? (dy > 0 ? 1 : -1) : 0)
                if next != direction {
                    direction = next
                    if next != .zero { playHaptic("selection") }
                    let diagonal = next.x != 0 && next.y != 0 ? 0.7071 : 1
                    changed(next.x * diagonal, next.y * diagonal)
                }
            }
            .onEnded { _ in direction = .zero; changed(0, 0) })
    }

    struct Cross: Shape {
        let arm: CGFloat
        func path(in rect: CGRect) -> Path {
            let c = CGPoint(x: rect.midX, y: rect.midY), h = arm / 2, r = arm * 0.18
            var path = Path()
            path.addRoundedRect(in: CGRect(x: c.x - h, y: rect.minY, width: arm, height: rect.height), cornerSize: CGSize(width: r, height: r))
            path.addRoundedRect(in: CGRect(x: rect.minX, y: c.y - h, width: rect.width, height: arm), cornerSize: CGSize(width: r, height: r))
            return path.normalized(eoFill: false)
        }
    }
}

/// A stick that appears where the thumb lands (anywhere in its area) and reads -1…1.
private struct Joystick: View {
    let look: PadLook
    let size: CGFloat
    let changed: (Double, Double, Bool) -> Void
    @State private var origin: CGPoint?
    @State private var knob = CGPoint.zero

    var body: some View {
        let radius = size * 0.38
        GeometryReader { proxy in
            let home = CGPoint(x: proxy.size.width / 2, y: proxy.size.height - size / 2)
            let center = origin ?? home
            ZStack {
                look.surface(Circle(), pressed: false)
                    .frame(width: radius * 2, height: radius * 2)
                    .position(center)
                look.surface(Circle(), pressed: origin != nil, tint: look.accent)
                    .frame(width: size * 0.36, height: size * 0.36)
                    .position(x: center.x + knob.x, y: center.y + knob.y)
            }
            .opacity(origin == nil ? look.opacity * 0.7 : look.opacity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let start = origin ?? value.startLocation
                    if origin == nil { origin = start }
                    var d = CGPoint(x: value.location.x - start.x, y: value.location.y - start.y)
                    let length = hypot(d.x, d.y)
                    if length > radius { d = CGPoint(x: d.x / length * radius, y: d.y / length * radius) }
                    knob = d
                    let n = CGPoint(x: d.x / radius, y: d.y / radius)
                    // A small dead zone in the middle.
                    let live = hypot(n.x, n.y) > 0.12
                    changed(live ? n.x : 0, live ? n.y : 0, true)
                }
                .onEnded { _ in
                    withAnimation(.spring(duration: 0.25)) { origin = nil; knob = .zero }
                    changed(0, 0, false)
                })
        }
        .frame(width: size * 1.6, height: size * 1.7)
    }
}

private struct PadButtons: View {
    let names: [String]
    let look: PadLook
    let labels: [String: Any]
    let changed: (String, Bool) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: look.size * 0.14) {
            // B sits lower-left of A, like a handheld's.
            ForEach(Array(names.reversed().enumerated()), id: \.offset) { index, name in
                PadButton(name: name, label: labels[name] as? String ?? name.uppercased(), look: look, changed: changed)
                    .padding(.bottom, index == names.count - 1 && names.count > 1 ? look.size * 0.32 : 0)
            }
        }
    }
}

private struct PadButton: View {
    let name: String
    let label: String
    let look: PadLook
    let changed: (String, Bool) -> Void
    @State private var down = false

    var body: some View {
        let side = name == "start" ? look.size * 0.36 : look.size * 0.52
        ZStack {
            if look.style == "pixel" {
                look.surface(RoundedRectangle(cornerRadius: 4), pressed: down, tint: name == "a" ? look.accent : look.color)
            } else {
                look.surface(Circle(), pressed: down, tint: name == "a" ? look.accent : look.color)
            }
            Text(label)
                .font(.system(size: side * 0.34, weight: .heavy, design: look.style == "pixel" ? .monospaced : .rounded))
                .foregroundStyle(look.style == "glass" ? Color.white : look.style == "pixel" ? Color.black : (name == "a" ? look.accent : look.color))
                .offset(y: look.style == "pixel" && down ? 4 : 0)
        }
        .frame(width: side, height: side)
        .scaleEffect(down && look.style != "pixel" ? 0.92 : 1)
        .opacity(look.opacity)
        .contentShape(Circle().inset(by: -10))
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !down else { return }
                down = true
                playHaptic("light")
                changed(name, true)
            }
            .onEnded { _ in
                down = false
                changed(name, false)
            })
        .animation(.spring(duration: 0.15), value: down)
    }
}

/// The module's `color(_:)`, for types with a `color` of their own.
func colorValue(_ value: Any?) -> Color? { color(value) }
