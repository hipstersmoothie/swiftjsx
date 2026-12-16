import Foundation

/// Sounds made from math: game and UI sound effects, instrument notes and
/// looping ambient beds, rendered into mono samples at `Synth.rate`. Gadgets
/// get them with no files and no network (`playSound("coin")`,
/// `playNotes(…)`, `useMusic("rain")`).
enum Synth {
    static let rate = 44_100.0

    static let effects = ["tap", "click", "pop", "bubble", "coin", "jump", "laser", "explosion", "hit", "powerUp",
                          "success", "error", "whoosh", "tick", "bell", "notify", "kick", "snare", "hat", "clap"] + chipEffects
    static let ambients = ["white", "pink", "brown", "rain", "ocean", "wind", "fire"]
    static let instruments = ["piano", "sine", "square", "pulse", "triangle", "saw", "noise", "pluck", "bell", "organ", "bass", "marimba", "drums"]

    /// A sound effect by name (nil: no such effect).
    static func effect(_ name: String) -> [Float]? {
        rawEffect(name).map(limit)
    }

    private static func rawEffect(_ name: String) -> [Float]? {
        var rng = Noise(seed: 12_345)
        switch name {
        case "tap":
            return render(0.05) { t, _ in sin(2 * .pi * 1100 * t) * exp(-t * 90) * 0.6 }
        case "click":
            var hp = HighPass(cutoff: 3000)
            return render(0.02) { t, _ in hp.process(rng.next()) * exp(-t * 300) * 0.8 }
        case "tick":
            return render(0.012) { t, _ in sin(2 * .pi * 3200 * t) * exp(-t * 400) * 0.5 }
        case "pop":
            return sweep(0.09, from: 900, to: 280, shape: sine) { t in exp(-t * 35) * 0.7 }
        case "bubble":
            return sweep(0.13, from: 300, to: 1300, shape: sine) { t in sin(.pi * min(t / 0.13, 1)) * 0.6 }
        case "coin":
            return render(0.35) { t, _ in
                let f = t < 0.07 ? 988.0 : 1319.0
                return square(f * t) * (t < 0.07 ? 0.35 : 0.35 * exp(-(t - 0.07) * 9))
            }
        case "jump":
            return sweep(0.2, from: 280, to: 760, shape: square) { t in 0.3 * (1 - t / 0.2) }
        case "laser":
            return sweep(0.26, from: 1600, to: 180, shape: saw) { t in 0.35 * exp(-t * 8) }
        case "explosion":
            var lp = LowPass(cutoff: 1400)
            return render(0.9) { t, _ in
                lp.cutoff = 1400 * exp(-t * 3) + 120
                return lp.process(rng.next()) * exp(-t * 4.5) * 1.6
            }
        case "hit":
            var lp = LowPass(cutoff: 2400)
            return render(0.14) { t, _ in (lp.process(rng.next()) * 0.6 + sin(2 * .pi * 150 * t) * 0.6) * exp(-t * 30) }
        case "powerUp":
            return render(0.55) { t, _ in
                let step = floor(t / 0.05)
                let f = 400 * pow(2, step / 5) * (1 + 0.02 * sin(2 * .pi * 30 * t))
                return square(f * t) * 0.25 * (1 - t / 0.55)
            }
        case "success":
            return notes([(72, 0, 0.1), (76, 0.09, 0.1), (79, 0.18, 0.1), (84, 0.27, 0.35)], instrument: "triangle", volume: 0.5)
        case "error":
            return notes([(57, 0, 0.14), (53, 0.16, 0.26)], instrument: "square", volume: 0.3)
        case "notify":
            return notes([(81, 0, 0.5), (88, 0.12, 0.7)], instrument: "bell", volume: 0.45)
        case "bell":
            return notes([(81, 0, 1.4)], instrument: "bell", volume: 0.6)
        case "whoosh":
            var bp = BandPass(center: 400, q: 1.2)
            return render(0.45) { t, _ in
                let x = t / 0.45
                bp.center = 300 + 2400 * sin(.pi * x)
                return bp.process(rng.next()) * sin(.pi * x) * 1.4
            }
        case "kick", "snare", "hat", "clap":
            return drum(name, volume: 0.8)
        default:
            return chipEffect(name)
        }
    }

    /// A note: `[midi, start seconds, duration seconds]` in one instrument, mixed.
    static func notes(_ list: [(midi: Double, time: Double, duration: Double)], instrument: String, volume: Double) -> [Float] {
        notes(list.map { Note(midi: $0.midi, time: $0.time, duration: $0.duration, instrument: instrument, volume: volume, drum: nil) })
    }

    struct Note {
        var midi: Double
        var time: Double
        var duration: Double
        var instrument: String
        var volume: Double
        /// A drum hit instead of a pitched note ("kick", "snare", "hat", "clap", "tom").
        var drum: String?
    }

    /// Mixes notes into one buffer, each in its instrument (the tail of the
    /// last note rings out).
    static func notes(_ notes: [Note]) -> [Float] {
        let rendered = notes.map { note in (note, note.drum.map { drum($0, volume: note.volume) } ?? tone(note)) }
        let length = rendered.map { Int($0.0.time * rate) + $0.1.count }.max() ?? 0
        var out = [Float](repeating: 0, count: length)
        for (note, samples) in rendered {
            let start = Int(note.time * rate)
            for i in samples.indices { out[start + i] += samples[i] }
        }
        return limit(out)
    }

    /// One pitched note in `instrument`: held for `duration`, then its release.
    static func tone(_ note: Note) -> [Float] {
        let f = 440 * pow(2, (note.midi - 69) / 12)
        let held = max(note.duration, 0.02)
        let v = note.volume
        switch note.instrument {
        case "pluck":
            return karplus(f, length: held + 0.6, volume: v)
        case "bell":
            return render(held + 1.2) { t, _ in sin(2 * .pi * f * t + 2.4 * exp(-t * 2.5) * sin(2 * .pi * f * 3.5 * t)) * exp(-t * 2.2) * v * 0.6 }
        case "marimba":
            return render(min(held, 0.6) + 0.4) { t, _ in (sin(2 * .pi * f * t) * exp(-t * 7) + 0.3 * sin(2 * .pi * f * 4 * t) * exp(-t * 25)) * v * 0.6 }
        case "piano":
            let decay = 1.2 + 2.5 * exp(-(f - 100) / 500)
            return render(held + 0.35) { t, _ in
                let release = t > held ? exp(-(t - held) * 14) : 1
                let partials = sin(2 * .pi * f * t) + 0.5 * sin(4 * .pi * f * t) * exp(-t * 2) + 0.25 * sin(6 * .pi * f * t) * exp(-t * 4) + 0.1 * sin(8 * .pi * f * t) * exp(-t * 6)
                return partials * exp(-t / decay * 1.6) * release * min(t / 0.004, 1) * v * 0.45
            }
        case "organ":
            return sustained(f, held: held, volume: v * 0.3) { p in sin(p) + 0.5 * sin(2 * p) + 0.25 * sin(4 * p) + 0.12 * sin(8 * p) }
        case "bass":
            var lp = LowPass(cutoff: 700)
            return sustained(f, held: held, volume: v * 0.55) { p in lp.process(saw(p / (2 * .pi))) }
        case "square":
            return sustained(f, held: held, volume: v * 0.25) { p in square(p / (2 * .pi)) }
        case "saw":
            return sustained(f, held: held, volume: v * 0.25) { p in saw(p / (2 * .pi)) }
        case "pulse":
            // A 25% pulse: the thin, bright lead of 8-bit music.
            return sustained(f, held: held, volume: v * 0.22) { p in (p / (2 * .pi)).truncatingRemainder(dividingBy: 1) < 0.25 ? 1 : -1 }
        case "noise":
            var rng = Noise(seed: UInt64(f))
            var hold = 0.0, phase = 0.0
            return sustained(f, held: held, volume: v * 0.3) { _ in
                phase += f * 2 / rate
                if phase >= 1 { phase -= floor(phase); hold = rng.next() }
                return hold
            }
        case "triangle":
            return sustained(f, held: held, volume: v * 0.5) { p in triangle(p / (2 * .pi)) }
        default:
            return sustained(f, held: held, volume: v * 0.5) { p in sin(p) }
        }
    }

    /// A drum hit.
    static func drum(_ name: String, volume v: Double) -> [Float] {
        var rng = Noise(seed: 77)
        switch name {
        case "kick":
            var phase = 0.0
            return render(0.35) { t, dt in
                phase += 2 * .pi * (45 + 110 * exp(-t * 30)) * dt
                return sin(phase) * exp(-t * 9) * v
            }
        case "snare":
            var hp = HighPass(cutoff: 1200)
            return render(0.22) { t, _ in (hp.process(rng.next()) * 0.7 * exp(-t * 18) + sin(2 * .pi * 185 * t) * 0.5 * exp(-t * 30)) * v }
        case "hat":
            var hp = HighPass(cutoff: 7000)
            return render(0.06) { t, _ in hp.process(rng.next()) * exp(-t * 70) * v * 0.8 }
        case "clap":
            var bp = BandPass(center: 1500, q: 1.5)
            return render(0.25) { t, _ in
                let bursts = t < 0.03 ? (sin(2 * .pi * t / 0.01) > 0 ? 1.0 : 0.3) : exp(-(t - 0.03) * 22)
                return bp.process(rng.next()) * bursts * v * 1.8
            }
        default: // "tom"
            var phase = 0.0
            return render(0.4) { t, dt in
                phase += 2 * .pi * (110 + 60 * exp(-t * 15)) * dt
                return sin(phase) * exp(-t * 8) * v
            }
        }
    }

    /// A looping bed (noise, rain, ocean…): `seconds` long, its ends crossfaded
    /// so it loops without a click.
    static func ambient(_ name: String, seconds: Double = 12) -> [Float]? {
        guard ambients.contains(name) else { return nil }
        var rng = Noise(seed: 2024)
        var pink = PinkNoise()
        var brown = 0.0
        var lp = LowPass(cutoff: 600), hp = HighPass(cutoff: 2000), bp = BandPass(center: 500, q: 0.7)
        let fade = 1.5
        let total = seconds + fade
        let raw = render(total) { t, _ in
            let w = rng.next()
            switch name {
            case "white":
                return w * 0.25
            case "pink":
                return pink.process(w) * 0.25
            case "brown":
                brown = (brown + w * 0.02) * 0.998
                return brown * 3
            case "rain":
                let drops = rng.uniform() < 0.0015 ? rng.uniform() * 0.6 : 0
                return hp.process(pink.process(w)) * 0.35 + lp.process(drops)
            case "ocean":
                // A wave every 6 seconds: louder and brighter as it breaks.
                let swell = 0.25 + 0.75 * pow(0.5 + 0.5 * sin(2 * .pi * t / 6), 2)
                lp.cutoff = 300 + 900 * swell
                return lp.process(pink.process(w)) * swell * 0.9
            case "wind":
                bp.center = 350 + 250 * sin(2 * .pi * t / 4) + 120 * sin(2 * .pi * t / 1.7)
                return bp.process(pink.process(w)) * (0.6 + 0.3 * sin(2 * .pi * t / 3)) * 1.2
            default: // fire: a low rumble and crackles
                brown = (brown + w * 0.02) * 0.997
                let crackle = rng.uniform() < 0.0008 ? (rng.uniform() * 2 - 1) * 0.8 : 0
                return brown * 1.5 + hp.process(crackle)
            }
        }
        let n = Int(seconds * rate), f = Int(fade * rate)
        var out = Array(raw[0..<n])
        for i in 0..<f {
            let x = Float(i) / Float(f)
            out[i] = out[i] * x + raw[n + i] * (1 - x)
        }
        return limit(out)
    }

    /// `midi` from "C4", "F#3", "Bb5" or a number ("60").
    static func midi(_ note: String) -> Double? {
        if let number = Double(note) { return number }
        let letters: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        var chars = Array(note.trimmingCharacters(in: .whitespaces))
        guard let first = chars.first.map({ Character($0.uppercased()) }), let base = letters[first] else { return nil }
        chars.removeFirst()
        var semitone = base
        while let c = chars.first, c == "#" || c == "b" || c == "♯" || c == "♭" {
            semitone += (c == "#" || c == "♯") ? 1 : -1
            chars.removeFirst()
        }
        guard let octave = Int(String(chars)) else { return nil }
        return Double((octave + 1) * 12 + semitone)
    }

    // MARK: Building blocks

    static func render(_ seconds: Double, _ sample: (Double, Double) -> Double) -> [Float] {
        let n = Int(seconds * rate), dt = 1 / rate
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n { out[i] = Float(sample(Double(i) * dt, dt)) }
        return out
    }

    /// A pitch sweep (exponential) in `shape` (a function of phase in cycles).
    static func sweep(_ seconds: Double, from: Double, to: Double, shape: (Double) -> Double, amplitude: (Double) -> Double) -> [Float] {
        var phase = 0.0
        return render(seconds) { t, dt in
            phase += from * pow(to / from, t / seconds) * dt
            return shape(phase) * amplitude(t)
        }
    }

    /// A held note: a short attack, held for `held`, then a 60 ms release.
    static func sustained(_ f: Double, held: Double, volume: Double, _ wave: (Double) -> Double) -> [Float] {
        render(held + 0.06) { t, _ in
            let envelope = min(t / 0.006, 1) * (t > held ? max(1 - (t - held) / 0.06, 0) : 1)
            return wave(2 * .pi * f * t) * envelope * volume
        }
    }

    /// A plucked string (Karplus–Strong).
    static func karplus(_ f: Double, length: Double, volume: Double) -> [Float] {
        var rng = Noise(seed: UInt64(f * 100))
        let period = max(Int(rate / f), 2)
        var line = (0..<period).map { _ in rng.next() }
        var index = 0
        return render(length) { _, _ in
            let next = (index + 1) % period
            let out = line[index]
            line[index] = 0.996 * 0.5 * (line[index] + line[next])
            index = next
            return out * volume * 0.5
        }
    }

    static func sine(_ cycles: Double) -> Double { sin(2 * .pi * cycles) }
    static func square(_ cycles: Double) -> Double { cycles.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : -1 }
    static func saw(_ cycles: Double) -> Double { 2 * cycles.truncatingRemainder(dividingBy: 1) - 1 }
    static func triangle(_ cycles: Double) -> Double { 1 - 4 * abs(cycles.truncatingRemainder(dividingBy: 1) - 0.5) }

    /// Scales down only if it would clip.
    static func limit(_ samples: [Float]) -> [Float] {
        let peak = samples.reduce(0) { max($0, abs($1)) }
        guard peak > 0.98 else { return samples }
        let scale = 0.98 / peak
        return samples.map { $0 * scale }
    }

    /// A buffer at a different pitch (and so speed): `rate` 2 is an octave up.
    static func resample(_ samples: [Float], rate: Double) -> [Float] {
        guard rate > 0, abs(rate - 1) > 0.001, samples.count > 1 else { return samples }
        let n = Int(Double(samples.count) / rate)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let x = Double(i) * rate, j = Int(x), frac = Float(x - Double(j))
            out[i] = j + 1 < samples.count ? samples[j] * (1 - frac) + samples[j + 1] * frac : samples[min(j, samples.count - 1)]
        }
        return out
    }

    struct Noise {
        var state: UInt64
        init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9 : seed }
        mutating func uniform() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state % 1_000_000) / 1_000_000
        }
        mutating func next() -> Double { uniform() * 2 - 1 }
    }

    struct PinkNoise {
        var b = [Double](repeating: 0, count: 3)
        mutating func process(_ white: Double) -> Double {
            b[0] = 0.99765 * b[0] + white * 0.0990460
            b[1] = 0.96300 * b[1] + white * 0.2965164
            b[2] = 0.57000 * b[2] + white * 1.0526913
            return (b[0] + b[1] + b[2] + white * 0.1848) * 0.25
        }
    }

    struct LowPass {
        var cutoff: Double
        var y = 0.0
        mutating func process(_ x: Double) -> Double {
            let a = 1 - exp(-2 * .pi * cutoff / Synth.rate)
            y += a * (x - y)
            return y
        }
    }

    struct HighPass {
        var low: LowPass
        init(cutoff: Double) { low = LowPass(cutoff: cutoff) }
        mutating func process(_ x: Double) -> Double { x - low.process(x) }
    }

    /// A state-variable band-pass.
    struct BandPass {
        var center: Double
        var q: Double
        var low = 0.0, band = 0.0
        mutating func process(_ x: Double) -> Double {
            let f = 2 * sin(.pi * min(center, Synth.rate / 6) / Synth.rate)
            low += f * band
            let high = x - low - band / q
            band += f * high
            return band
        }
    }
}
