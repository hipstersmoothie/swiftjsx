import Foundation
#if canImport(CoreMotion)
import CoreMotion
#endif
#if canImport(CoreHaptics)
import CoreHaptics
#endif

/// `useDeviceMotion()`: the phone's attitude written into a shared value on
/// the main thread (60 times a second by default), so animated styles follow
/// the tilt in the same frame (parallax cards, a level, a marble). Like a
/// scroll offset, the JS thread hears it about 10 times a second.
///
/// The value: `tilt: { x, y }` (-1…1, relative to how the phone was held when
/// it started: x is left/right, y is towards/away), `roll`, `pitch`, `yaw`
/// (radians, absolute), `gravity` and `acceleration` ({ x, y, z } in g).
/// Device motion needs no permission. Where there's no motion sensor (the
/// simulator, a Mac) the value stays at rest.
@MainActor
final class MotionDriver {
    private var subscribers: [Int: Double] = [:]  // shared value id → interval
    var push: (Int, [String: Any]) -> Void = { _, _ in }
    #if canImport(CoreMotion) && !os(macOS)
    private let manager = CMMotionManager()
    private var reference: (roll: Double, pitch: Double)?
    #endif

    var isAvailable: Bool {
        #if canImport(CoreMotion) && !os(macOS)
        manager.isDeviceMotionAvailable
        #else
        false
        #endif
    }

    func start(_ id: Int, interval: Double) {
        subscribers[id] = max(1.0 / 120, interval)
        restart()
    }

    func stop(_ id: Int) {
        subscribers[id] = nil
        restart()
    }

    func close() {
        subscribers = [:]
        restart()
    }

    private func restart() {
        #if canImport(CoreMotion) && !os(macOS)
        guard manager.isDeviceMotionAvailable else { return }
        guard let interval = subscribers.values.min() else {
            manager.stopDeviceMotionUpdates()
            reference = nil
            return
        }
        manager.deviceMotionUpdateInterval = interval
        if manager.isDeviceMotionActive { return }
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            MainActor.assumeIsolated { self?.update(motion) }
        }
        #endif
    }

    #if canImport(CoreMotion) && !os(macOS)
    private func update(_ motion: CMDeviceMotion) {
        let roll = motion.attitude.roll, pitch = motion.attitude.pitch
        let start = reference ?? (roll, pitch)
        if reference == nil { reference = start }
        // A quarter turn from the starting pose is full tilt.
        func tilt(_ delta: Double) -> Double { max(-1, min(1, delta / (.pi / 4))) }
        let value: [String: Any] = [
            "tilt": ["x": tilt(roll - start.roll), "y": tilt(pitch - start.pitch)],
            "roll": roll, "pitch": pitch, "yaw": motion.attitude.yaw,
            "gravity": ["x": motion.gravity.x, "y": motion.gravity.y, "z": motion.gravity.z],
            "acceleration": ["x": motion.userAcceleration.x, "y": motion.userAcceleration.y, "z": motion.userAcceleration.z],
        ]
        for id in subscribers.keys { push(id, value) }
    }
    #endif

    /// The value before the first reading (and always, without a sensor).
    static let rest: [String: Any] = [
        "tilt": ["x": 0, "y": 0], "roll": 0, "pitch": 0, "yaw": 0,
        "gravity": ["x": 0, "y": -1, "z": 0], "acceleration": ["x": 0, "y": 0, "z": 0],
    ]
}

/// `playHaptics(pattern)`: a Core Haptics pattern, either a preset name or
/// events `{ time, type: "tap" | "buzz", duration, intensity, sharpness }`
/// (seconds; 0…1). Taps are short clicks; buzzes hold for `duration`.
@MainActor
final class HapticPlayer {
    #if canImport(CoreHaptics) && os(iOS)
    private var engine: CHHapticEngine?
    #endif

    static let presets: [String: [[String: Any]]] = [
        "heartbeat": [["time": 0, "intensity": 0.9, "sharpness": 0.3], ["time": 0.14, "intensity": 0.6, "sharpness": 0.2],
                      ["time": 0.8, "intensity": 0.9, "sharpness": 0.3], ["time": 0.94, "intensity": 0.6, "sharpness": 0.2]],
        "drumroll": drumroll,
        "rumble": [["time": 0, "type": "buzz", "duration": 0.6, "intensity": 0.8, "sharpness": 0.1]],
        "dice": [["time": 0, "intensity": 0.7, "sharpness": 0.8], ["time": 0.09, "intensity": 0.5, "sharpness": 0.9],
                 ["time": 0.16, "intensity": 0.35, "sharpness": 0.9], ["time": 0.21, "intensity": 0.2, "sharpness": 1]],
        "levelUp": [["time": 0, "intensity": 0.4, "sharpness": 0.5], ["time": 0.1, "intensity": 0.6, "sharpness": 0.6],
                    ["time": 0.2, "intensity": 0.8, "sharpness": 0.7],
                    ["time": 0.3, "type": "buzz", "duration": 0.25, "intensity": 1, "sharpness": 0.8]],
        "sparkle": sparkle,
    ]

    // Built apart from `presets`: older compilers give up on one big literal.
    private static let drumroll: [[String: Any]] = {
        var events: [[String: Any]] = (0..<12).map { (i: Int) -> [String: Any] in
            let step = Double(i) * 0.05
            return ["time": step, "intensity": 0.4 + step, "sharpness": 0.6]
        }
        events.append(["time": 0.7, "intensity": 1, "sharpness": 0.9])
        return events
    }()

    private static let sparkle: [[String: Any]] = {
        let intensities: [Double] = [0.3, 0.6, 0.4, 0.8, 0.3, 0.5, 0.2, 0.4]
        return intensities.enumerated().map { (i: Int, intensity: Double) -> [String: Any] in
            ["time": Double(i) * 0.045, "intensity": intensity, "sharpness": 1]
        }
    }()

    /// Events from a preset name or an array; nil with a message when invalid.
    static func events(_ pattern: Any?) -> Result<[[String: Any]], DeviceServices.DeviceError> {
        if let name = pattern as? String {
            guard let preset = presets[name] else {
                return .failure(DeviceServices.DeviceError(message: "Unknown haptic pattern \"\(name)\". Presets: \(presets.keys.sorted().joined(separator: ", ")), or an array of events."))
            }
            return .success(preset)
        }
        guard let list = pattern as? [[String: Any]], !list.isEmpty else {
            return .failure(DeviceServices.DeviceError(message: "playHaptics needs a preset name or an array of events { time, type, intensity, sharpness, duration }."))
        }
        guard list.count <= 200 else { return .failure(DeviceServices.DeviceError(message: "A haptic pattern can have at most 200 events.")) }
        let end = list.map { number($0["time"]) + number($0["duration"]) }.max() ?? 0
        guard end <= 30 else { return .failure(DeviceServices.DeviceError(message: "A haptic pattern can last at most 30 seconds.")) }
        return .success(list)
    }

    private static func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? 0 }

    func play(_ events: [[String: Any]]) throws {
        #if canImport(CoreHaptics) && os(iOS)
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        let hapticEvents = events.map { event -> CHHapticEvent in
            let clamp = { (v: Any?, d: Double) in Float(max(0, min(1, (v as? NSNumber)?.doubleValue ?? d))) }
            let parameters = [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: clamp(event["intensity"], 0.7)),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: clamp(event["sharpness"], 0.5)),
            ]
            let time = max(0, Self.number(event["time"]))
            if event["type"] as? String == "buzz" {
                return CHHapticEvent(eventType: .hapticContinuous, parameters: parameters, relativeTime: time,
                                     duration: max(0.01, Self.number(event["duration"]).nonZero ?? 0.3))
            }
            return CHHapticEvent(eventType: .hapticTransient, parameters: parameters, relativeTime: time)
        }
        let pattern = try CHHapticPattern(events: hapticEvents, parameters: [])
        if engine == nil {
            let made = try CHHapticEngine()
            made.isAutoShutdownEnabled = true
            made.resetHandler = { [weak made] in try? made?.start() }
            engine = made
        }
        try engine?.start()
        try engine?.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        #endif
    }

    func close() {
        #if canImport(CoreHaptics) && os(iOS)
        engine?.stop()
        engine = nil
        #endif
    }
}

private extension Double {
    var nonZero: Double? { self == 0 ? nil : self }
}
