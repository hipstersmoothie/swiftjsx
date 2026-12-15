import AVFoundation
import Foundation
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler

/// Sound: the synthesizer, notes, decoding, pitch detection, and the JS API in a guest.
@MainActor
@Suite(.serialized) struct AudioTests {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/audio/App.tsx")

    @Test func everyBuiltInMakesSound() throws {
        for name in Synth.effects {
            let samples = try #require(Synth.effect(name), "\(name)")
            let peak = samples.map(abs).max() ?? 0
            #expect(samples.count > 200 && peak > 0.05 && peak <= 1, "\(name): \(samples.count) samples, peak \(peak)")
        }
        for name in Synth.ambients {
            let samples = try #require(Synth.ambient(name, seconds: 2), "\(name)")
            #expect(samples.count == Int(2 * Synth.rate))
            let rms = sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count))
            #expect(rms > 0.005 && samples.allSatisfy { abs($0) <= 1 }, "\(name): rms \(rms)")
        }
        for instrument in Synth.instruments where instrument != "drums" {
            let samples = Synth.tone(.init(midi: 60, time: 0, duration: 0.3, instrument: instrument, volume: 0.8, drum: nil))
            #expect((samples.map(abs).max() ?? 0) > 0.05, "\(instrument)")
        }
        #expect(Synth.effect("kazoo") == nil && Synth.ambient("kazoo") == nil)
    }

    @Test func notesParseAndMix() throws {
        #expect(Synth.midi("C4") == 60 && Synth.midi("A4") == 69 && Synth.midi("F#3") == 54 && Synth.midi("Bb5") == 82 && Synth.midi("60") == 60)
        #expect(Synth.midi("H2") == nil && Synth.midi("C") == nil)
        let notes = try AudioCommands.notes(["notes": [["note": "C4"], ["note": 64, "time": 0.5], ["note": "snare", "instrument": "drums", "time": 1]],
                                             "duration": 0.25]).get()
        #expect(notes.count == 3 && notes[1].midi == 64 && notes[2].drum == "snare" && notes[0].duration == 0.25)
        let mixed = Synth.notes(notes)
        #expect(Double(mixed.count) / Synth.rate > 1.0)
        if case .failure(let error) = AudioCommands.notes(["notes": [["note": "C4", "instrument": "kazoo"]]]) {
            #expect(error.message.contains("piano"))
        } else { Issue.record("unknown instrument") }
        if case .failure(let error) = AudioCommands.notes(["notes": [["note": "blue"]]]) {
            #expect(error.message.contains("C4"))
        } else { Issue.record("bad note") }
        // Pitch up an octave: half as long.
        #expect(Synth.resample([Float](repeating: 0.5, count: 1000), rate: 2).count == 500)
    }

    @Test func pitchDetectionFindsTheNote() {
        let rate = 44_100.0
        let a440 = (0..<2048).map { Float(0.5 * sin(2 * .pi * 440 * Double($0) / rate)) }
        let reading = a440.withUnsafeBufferPointer { Pitch.analyze($0, sampleRate: rate) }
        let pitch = reading["pitch"] as? Double ?? 0
        #expect(abs(pitch - 440) < 3, "\(pitch)")
        #expect(reading["note"] as? String == "A4")
        #expect((reading["level"] as? Double ?? 0) > 0.7)
        let quiet = [Float](repeating: 0, count: 2048).withUnsafeBufferPointer { Pitch.analyze($0, sampleRate: rate) }
        #expect(quiet["pitch"] as? Double == 0 && quiet["level"] as? Double == 0)
        // A low E string, with harmonics, isn't read an octave up.
        let e2 = (0..<2048).map { i -> Float in
            let t = Double(i) / rate
            return Float(0.4 * sin(2 * .pi * 82.41 * t) + 0.3 * sin(2 * .pi * 164.8 * t) + 0.2 * sin(2 * .pi * 247.2 * t))
        }
        let low = e2.withUnsafeBufferPointer { Pitch.analyze($0, sampleRate: rate) }
        #expect(low["note"] as? String == "E2", "\(low)")
    }

    /// A WAV in a data: URL (what a recording round-trips as) decodes to stereo at 44.1 kHz.
    @Test func decodesDataURLs() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tone-\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 22_050)!
            buffer.frameLength = 22_050
            for i in 0..<22_050 { buffer.floatChannelData![0][i] = Float(0.3 * sin(2 * .pi * 330 * Double(i) / 22_050)) }
            try file.write(from: buffer)
        }
        let data = try Data(contentsOf: url)
        try? FileManager.default.removeItem(at: url)
        let clip = try await AudioDriver.decode(URL(string: "data:audio/wav;base64," + data.base64EncodedString())!)
        #expect(abs(clip.seconds - 1) < 0.02, "\(clip.seconds) s, \(clip.left.count) frames")
        #expect(clip.left.count == clip.right.count && (clip.left.map(abs).max() ?? 0) > 0.2)
        await #expect(throws: AudioDriver.AudioError.self) { try await AudioDriver.decode(URL(string: "data:audio/wav;base64,AAAA")!) }
    }

    /// From JS in a guest: sounds play out, unknown names and other hosts fail
    /// with a reason, and the microphone needs its permission.
    @Test func soundsFromAGuest() async throws {
        let compiler = GuestCompiler()
        defer { compiler.close() }
        let build = try await compiler.build(files: [
            "App.tsx": String(contentsOf: Self.fixture, encoding: .utf8),
            "main.tsx": "import App from \"./App\";\nimport { render } from \"swiftjsx\";\nrender(<App />);",
        ], entry: "main.tsx")
        #expect(build.errors.isEmpty, "\(build.errors)")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXAudio-\(UUID().uuidString)")
        let runtime = JSXRuntime(guest: GuestPolicy(appID: "audio.test", storageDirectory: root, network: .hosts([])))
        defer { runtime.close() }
        runtime.load(app: try #require(build.bundle))
        #expect(await eventually { runtime.texts().contains { $0.hasPrefix("music") } }, "\(runtime.texts()) \(runtime.error ?? "")")
        let texts = runtime.texts()
        #expect(texts.contains("coin finished"), "\(texts)")
        #expect(texts.contains("notes finished"), "\(texts)")
        #expect(texts.contains("loop stopped"), "\(texts)")
        #expect(texts.contains("music ok"), "\(texts)")
        let failed = try #require(texts.first { $0.hasPrefix("failed") })
        #expect(!failed.contains("pop:") && failed.contains("kazoo: Unknown sound") && failed.contains("elsewhere.test"), "\(failed)")
        #expect(texts.contains { $0.hasPrefix("mic:") && $0.contains("microphone") }, "\(texts)")
        #expect(runtime.error == nil)
    }
}
