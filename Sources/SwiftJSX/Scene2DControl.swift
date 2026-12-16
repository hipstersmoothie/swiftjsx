import SpriteKit

/// `<Sprite control="platformer">` (or "topdown", or `{ mode, speed, jump, … }`):
/// a character moved by the game input (`<VirtualPad>`, keys, controllers)
/// every frame on the main thread, with the details that make it feel right:
/// acceleration, coyote time (a jump just after running off a ledge still
/// counts), a jump buffer (a press just before landing jumps on landing), a
/// shorter hop when the button is let go early, and art frames per state
/// (`animations: { idle: [0], run: [1, 2], jump: [3], fall: [3] }`).
@MainActor
final class Controller2D {
    let id: Int
    var mode = "platformer"
    var speed: CGFloat = 150
    var jump: CGFloat = 430
    var acceleration: CGFloat = 1600
    var airControl: CGFloat = 0.65
    var maxFall: CGFloat = 900
    var coyote = 0.1, buffer = 0.12
    var animations: [String: [Int]] = [:]
    var fps = 10.0
    var flips = true
    var jumpSound: String?
    var enabled = true

    private var coyoteLeft = 0.0, bufferLeft = 0.0
    private var wasA = false, rising = false
    private var facing: CGFloat = 1
    private var state = "", stateTime = 0.0
    private var lastSpec = ""

    init(id: Int) { self.id = id }

    func configure(_ value: Any?) {
        let key = SceneModel.key(value)
        guard key != lastSpec else { return }
        lastSpec = key
        let spec = value as? [String: Any] ?? [:]
        mode = value as? String ?? spec["mode"] as? String ?? "platformer"
        func number(_ name: String, _ fallback: CGFloat) -> CGFloat { float(spec[name]).map { CGFloat($0) } ?? fallback }
        speed = number("speed", mode == "topdown" ? 130 : 150)
        jump = number("jump", 430)
        acceleration = number("acceleration", mode == "topdown" ? 1400 : 1600)
        airControl = number("airControl", 0.65)
        maxFall = number("maxFall", 900)
        coyote = Double(number("coyoteTime", 0.1))
        buffer = Double(number("jumpBuffer", 0.12))
        fps = Double(number("fps", 10))
        flips = spec["flip"] as? Bool ?? true
        jumpSound = spec["jumpSound"] as? String ?? (mode == "platformer" ? "jump" : nil)
        if jumpSound == "" || spec["jumpSound"] is NSNull { jumpSound = nil }
        enabled = spec["enabled"] as? Bool ?? true
        animations = [:]
        for (name, frames) in spec["animations"] as? [String: Any] ?? [:] {
            animations[name] = (frames as? [Any])?.compactMap { ($0 as? NSNumber)?.intValue } ?? ((frames as? NSNumber).map { [$0.intValue] } ?? [])
        }
    }

    func step(_ entry: Scene2DModel.Entry, pad: GamepadState, dt: CGFloat, model: Scene2DModel) {
        guard dt > 0, let body = entry.sprite.physicsBody, let scene = entry.sprite.scene else { return }
        let input = enabled ? pad : GamepadState()
        body.allowsRotation = false
        body.friction = 0
        body.linearDamping = 0
        var v = body.velocity
        if mode == "topdown" {
            body.affectedByGravity = false
            v.dx = approach(v.dx, CGFloat(input.x) * speed, acceleration * dt)
            v.dy = approach(v.dy, -CGFloat(input.y) * speed, acceleration * dt)
            body.velocity = v
            animate(entry, moving: hypot(v.dx, v.dy) > 12 ? "run" : "idle", dt: dt)
        } else {
            let grounded = onGround(entry.sprite, body: body, scene: scene)
            let accel = acceleration * (grounded ? 1 : airControl)
            v.dx = approach(v.dx, CGFloat(input.x) * speed, accel * dt)
            if input.a && !wasA { bufferLeft = buffer }
            if grounded && v.dy <= 1 { coyoteLeft = coyote; rising = false } else { coyoteLeft -= Double(dt) }
            bufferLeft -= Double(dt)
            if bufferLeft > 0 && coyoteLeft > 0 {
                v.dy = jump
                bufferLeft = 0
                coyoteLeft = 0
                rising = true
                if let jumpSound { model.runtime?.worklets.command?("soundPlay", ["source": jumpSound, "id": -900_000 - id, "volume": 0.6]) }
            }
            // Let go early: a shorter hop.
            if rising && !input.a && v.dy > 0 { v.dy *= 0.45; rising = false }
            if v.dy <= 0 { rising = false }
            v.dy = max(v.dy, -maxFall)
            body.velocity = v
            wasA = input.a
            animate(entry, moving: !grounded ? (v.dy > 0 ? "jump" : "fall") : abs(v.dx) > 12 ? "run" : "idle", dt: dt)
        }
        if flips, input.x != 0 { facing = input.x < 0 ? -1 : 1 }
        if flips, let sprite = entry.sprite as? SKSpriteNode {
            let magnitude = abs(sprite.xScale) == 0 ? 1 : abs(sprite.xScale)
            if sprite.xScale != facing * magnitude { sprite.xScale = facing * magnitude }
        }
    }

    private func approach(_ value: CGFloat, _ target: CGFloat, _ step: CGFloat) -> CGFloat {
        value < target ? min(value + step, target) : max(value - step, target)
    }

    /// Something solid right under its feet (three short rays down from its feet).
    private func onGround(_ sprite: SKNode, body: SKPhysicsBody, scene: SKScene) -> Bool {
        let frame = sprite.calculateAccumulatedFrame()
        guard let parent = sprite.parent else { return false }
        let bottom = parent.convert(CGPoint(x: frame.midX, y: frame.minY), to: scene)
        let half = frame.width * 0.38
        var hit = false
        for dx in [-half, 0, half] {
            // From just inside its feet (a ray that starts inside the floor never hits it, and
            // a resting body sinks into the floor a little) to a few points below.
            let start = CGPoint(x: bottom.x + dx, y: bottom.y + 3)
            let end = CGPoint(x: bottom.x + dx, y: bottom.y - 4)
            scene.physicsWorld.enumerateBodies(alongRayStart: start, end: end) { other, _, _, stop in
                if other !== body, other.categoryBitMask & Scene2DModel.solid != 0 {
                    hit = true
                    stop.pointee = true
                }
            }
            if hit { break }
        }
        return hit
    }

    private func animate(_ entry: Scene2DModel.Entry, moving next: String, dt: CGFloat) {
        guard !animations.isEmpty, let sprite = entry.sprite as? SKSpriteNode, !entry.frames.isEmpty else { return }
        if next != state { state = next; stateTime = 0 } else { stateTime += Double(dt) }
        let list = animations[state] ?? animations[state == "fall" ? "jump" : "idle"] ?? animations["idle"] ?? [0]
        guard !list.isEmpty else { return }
        let index = list[Int(stateTime * fps) % list.count]
        let texture = entry.frames[((index % entry.frames.count) + entry.frames.count) % entry.frames.count]
        if sprite.texture !== texture { sprite.texture = texture }
    }
}
