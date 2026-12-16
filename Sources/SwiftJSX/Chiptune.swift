import Foundation

// 8-bit sound: `playSfx({ wave, from, to, … })` (a sound effect described by
// its numbers, like the classic sfxr tools), retro effect presets for
// `playSound` ("blip", "shoot", "hurt"…), and `useSong(song)`: a looping
// chiptune written as note strings, rendered once and played as the music
// track. All made on the phone, no files.
extension Synth {
    /// The 8-bit effect presets `playSound` also knows.
    static let chipEffects = ["blip", "select", "shoot", "hurt", "pickup", "land", "dash", "zap", "boom", "win", "lose", "step", "spring", "door", "warp"]

    static func chipEffect(_ name: String) -> [Float]? {
        switch name {
        case "blip": return sfx(["wave": "pulse", "from": 1760, "duration": 0.06, "decay": 0.05, "volume": 0.5])
        case "select": return sfx(["wave": "square", "from": 660, "duration": 0.12, "arpeggio": [0, 12], "arpeggioRate": 0.05, "volume": 0.45])
        case "shoot": return sfx(["wave": "pulse", "from": 1400, "to": 300, "duration": 0.14, "duty": 0.25, "volume": 0.45])
        case "hurt": return sfx(["wave": "noise", "from": 900, "to": 200, "duration": 0.22, "volume": 0.7, "crush": 6])
        case "pickup": return sfx(["wave": "square", "from": 988, "duration": 0.18, "arpeggio": [0, 7, 12], "arpeggioRate": 0.045, "volume": 0.4])
        case "land": return sfx(["wave": "noise", "from": 300, "to": 80, "duration": 0.08, "volume": 0.6])
        case "dash": return sfx(["wave": "noise", "from": 400, "to": 2400, "duration": 0.18, "volume": 0.4])
        case "zap": return sfx(["wave": "saw", "from": 2200, "to": 110, "duration": 0.2, "vibrato": 2, "vibratoRate": 40, "volume": 0.35])
        case "boom": return sfx(["wave": "noise", "from": 600, "to": 40, "duration": 0.7, "volume": 0.9, "crush": 5])
        case "spring": return sfx(["wave": "triangle", "from": 220, "to": 880, "duration": 0.25, "vibrato": 1.5, "vibratoRate": 18, "volume": 0.6])
        case "step": return sfx(["wave": "noise", "from": 1200, "duration": 0.03, "volume": 0.3])
        case "door": return sfx(["wave": "square", "from": 110, "to": 70, "duration": 0.25, "volume": 0.35, "crush": 4])
        case "warp": return sfx(["wave": "pulse", "from": 200, "to": 2000, "duration": 0.45, "vibrato": 3, "vibratoRate": 12, "volume": 0.35])
        case "win":
            return song(["bpm": 200, "tracks": [["instrument": "pulse", "notes": "C5 E5 G5 C6 - - G5 C6 - - - -"],
                                               ["instrument": "triangle", "notes": "C3 . . . . . G3 C4 - - - -"]]], loop: false)
        case "lose":
            return song(["bpm": 160, "tracks": [["instrument": "pulse", "notes": "G4 F#4 F4 E4 - - - -"],
                                               ["instrument": "triangle", "notes": "C3 B2 Bb2 A2 - - - -"]]], loop: false)
        default: return nil
        }
    }

    // MARK: Sound effects from numbers

    /// `{ wave, from, to, duration, attack, decay, duty, vibrato, vibratoRate,
    /// arpeggio, arpeggioRate, crush, volume }`: pitches in Hz or note names.
    static func sfx(_ spec: [String: Any]) -> [Float] {
        func number(_ key: String, _ fallback: Double) -> Double {
            if let n = spec[key] as? NSNumber { return n.doubleValue }
            if let n = spec[key] as? Double { return n }
            if let n = spec[key] as? Int { return Double(n) }
            return fallback
        }
        func pitch(_ key: String) -> Double? {
            if let name = spec[key] as? String, let midi = midi(name) { return 440 * pow(2, (midi - 69) / 12) }
            let value = number(key, .nan)
            return value.isNaN ? nil : value
        }
        let wave = spec["wave"] as? String ?? "square"
        let from = min(max(pitch("from") ?? 440, 20), 12_000)
        let to = min(max(pitch("to") ?? from, 20), 12_000)
        let duration = min(max(number("duration", 0.2), 0.01), 3)
        let attack = min(max(number("attack", 0.004), 0.001), duration)
        let decay = min(max(number("decay", duration * 0.6), 0.005), duration)
        let duty = min(max(number("duty", 0.5), 0.05), 0.95)
        let vibrato = number("vibrato", 0), vibratoRate = number("vibratoRate", 8)
        let arpeggio = (spec["arpeggio"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.doubleValue ?? ($0 as? Double) ?? ($0 as? Int).map(Double.init) }
        let arpeggioRate = max(number("arpeggioRate", 0.06), 0.01)
        let crush = number("crush", 0)
        let volume = min(max(number("volume", 0.5), 0), 1)
        var rng = Noise(seed: 99)
        var phase = 0.0
        var noiseHold = 0.0, noisePhase = 0.0
        return limit(render(duration) { t, dt in
            let p = t / duration
            var f = from * pow(to / from, p)
            if !arpeggio.isEmpty { f *= pow(2, arpeggio[Int(t / arpeggioRate) % arpeggio.count] / 12) }
            if vibrato != 0 { f *= pow(2, vibrato * sin(2 * .pi * vibratoRate * t) / 12) }
            phase += f * dt
            var sample: Double
            switch wave {
            case "noise":
                // Noise held for a period set by the pitch: lower is rumblier (the classic noise channel).
                noisePhase += f * dt * 2
                if noisePhase >= 1 { noisePhase -= floor(noisePhase); noiseHold = rng.next() }
                sample = noiseHold
            case "triangle": sample = triangle(phase)
            case "saw": sample = saw(phase)
            case "sine": sample = sine(phase)
            case "pulse": sample = phase.truncatingRemainder(dividingBy: 1) < duty * 0.5 ? 1 : -1
            default: sample = phase.truncatingRemainder(dividingBy: 1) < duty ? 1 : -1
            }
            if crush >= 1 { let levels = pow(2, crush); sample = (sample * levels).rounded() / levels }
            let release = duration - decay
            let envelope = min(t / attack, 1) * (t > release ? max(0, 1 - (t - release) / decay) : 1)
            return sample * envelope * volume * (wave == "triangle" || wave == "sine" ? 0.9 : 0.5)
        })
    }

    // MARK: Songs

    /// The longest song rendered (seconds).
    static let maxSongSeconds = 90.0

    /// `{ bpm, steps, tracks: [{ instrument, notes: "C5 - E5 . G5 …", volume, octave }] }`:
    /// each token one step (a 16th note by default). A note name starts a note,
    /// "-" holds the one before, "." rests; "C4+E4+G4" is a chord. Drums take
    /// k (kick), s (snare), h (hat), c (clap), t (tom). Shorter tracks repeat to
    /// fill the longest. Looping songs wrap their tails to the start, so the loop is seamless.
    static func song(_ spec: [String: Any], loop: Bool = true) -> [Float]? {
        let bpm = min(max((spec["bpm"] as? NSNumber)?.doubleValue ?? Double(spec["bpm"] as? Int ?? 120), 30), 400)
        let steps = max((spec["steps"] as? NSNumber)?.intValue ?? 4, 1)
        let stepSeconds = 60 / bpm / Double(steps)
        let swing = min(max((spec["swing"] as? NSNumber)?.doubleValue ?? 0, 0), 0.5)
        guard let tracks = spec["tracks"] as? [[String: Any]], !tracks.isEmpty else { return nil }
        let parsed = tracks.map { track -> (tokens: [String], track: [String: Any]) in
            let text = track["notes"] as? String ?? ""
            let tokens = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "|" || $0 == "," }).map(String.init)
            return (tokens, track)
        }
        let length = parsed.map(\.tokens.count).max() ?? 0
        guard length > 0 else { return nil }
        let loopSeconds = min(Double(length) * stepSeconds, maxSongSeconds)
        var notes: [Note] = []
        for (tokens, track) in parsed where !tokens.isEmpty {
            var instrument = track["instrument"] as? String ?? "square"
            if !instruments.contains(instrument) { instrument = "square" }
            let volume = min(max((track["volume"] as? NSNumber)?.doubleValue ?? 0.6, 0), 1)
            let octave = (track["octave"] as? NSNumber)?.doubleValue ?? 0
            var step = 0
            while step < length {
                let token = tokens[step % tokens.count]
                defer { step += 1 }
                guard token != "-", token != ".", token != "_" else { continue }
                // How long it's held: the steps of "-" after it.
                var held = 1
                while step + held < length, tokens[(step + held) % tokens.count] == "-", (step + held) % tokens.count != 0 { held += 1 }
                let swingDelay = step % 2 == 1 ? swing * stepSeconds : 0
                let time = Double(step) * stepSeconds + swingDelay
                guard time < loopSeconds else { break }
                let duration = Double(held) * stepSeconds * (instrument == "drums" ? 1 : 0.92)
                for part in token.split(separator: "+").map(String.init) {
                    if instrument == "drums" {
                        let drums = ["k": "kick", "s": "snare", "h": "hat", "c": "clap", "t": "tom", "o": "hat"]
                        guard let name = drums[part.lowercased()] ?? (["kick", "snare", "hat", "clap", "tom"].contains(part) ? part : nil) else { continue }
                        notes.append(Note(midi: 60, time: time, duration: duration, instrument: "drums", volume: volume * (part == "o" ? 0.5 : 1), drum: name))
                    } else if let midi = midi(part) {
                        notes.append(Note(midi: midi + octave * 12, time: time, duration: duration, instrument: instrument, volume: volume, drum: nil))
                    }
                }
            }
        }
        guard !notes.isEmpty else { return [Float](repeating: 0, count: Int(loopSeconds * rate)) }
        if !loop { return self.notes(notes) }
        let loopSamples = Int(loopSeconds * rate)
        var out = [Float](repeating: 0, count: loopSamples)
        for note in notes {
            let samples = note.drum.map { drum($0, volume: note.volume) } ?? tone(note)
            let start = Int(note.time * rate)
            for i in samples.indices { out[(start + i) % loopSamples] += samples[i] }
        }
        return limit(out)
    }

    /// A sound source made of numbers: "sfx:{…}" and "song:{…}" (JSON), as `playSfx` and `useSong` send them.
    static func generated(_ source: String) -> [Float]? {
        func json(_ prefix: String) -> [String: Any]? {
            guard source.hasPrefix(prefix), let data = source.dropFirst(prefix.count).data(using: .utf8) else { return nil }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        if let spec = json("sfx:") { return sfx(spec) }
        if let spec = json("song:") { return song(spec, loop: spec["loop"] as? Bool ?? true) }
        return nil
    }
}
