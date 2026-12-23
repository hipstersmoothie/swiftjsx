import Foundation

/// Audio commands and the permission each needs (nil: none).
enum AudioCommands {
    static let all: [String: GuestCapability?] = [
        "soundPreload": nil, "soundPlay": nil, "notesPlay": nil, "soundStop": nil, "soundVolume": nil,
        "musicPlay": nil, "musicStop": nil, "musicVolume": nil,
        "micStart": .microphone, "micStop": nil, "recordStart": .microphone, "recordStop": nil,
        "listenStart": .speech, "listenStop": nil,
    ]

    static let maxNotes = 4000

    /// General MIDI drum numbers.
    static let drumNumbers: [Int: String] = [35: "kick", 36: "kick", 37: "clap", 38: "snare", 39: "clap", 40: "snare",
                                             41: "tom", 42: "hat", 43: "tom", 44: "hat", 45: "tom", 46: "hat", 47: "tom", 48: "tom", 50: "tom"]

    /// `notes: [{ note, time, duration, instrument, volume }]` with defaults
    /// from `args` (`instrument`, `volume`, `duration`).
    static func notes(_ args: [String: Any]) -> Result<[Synth.Note], AudioDriver.AudioError> {
        guard let list = args["notes"] as? [[String: Any]], !list.isEmpty else {
            return .failure(.init(message: "playNotes needs notes: [{ note: \"C4\", time: 0, duration: 0.5 }]"))
        }
        guard list.count <= maxNotes else { return .failure(.init(message: "playNotes takes up to \(maxNotes) notes")) }
        let defaultInstrument = args["instrument"] as? String ?? "piano"
        let defaultVolume = (args["volume"] as? NSNumber)?.doubleValue ?? 0.8
        let defaultDuration = (args["duration"] as? NSNumber)?.doubleValue ?? 0.4
        var notes: [Synth.Note] = []
        for (index, item) in list.enumerated() {
            let instrument = item["instrument"] as? String ?? defaultInstrument
            guard Synth.instruments.contains(instrument) else {
                return .failure(.init(message: "Unknown instrument \"\(instrument)\": use \(Synth.instruments.joined(separator: ", "))"))
            }
            let raw = item["note"]
            let time = (item["time"] as? NSNumber)?.doubleValue ?? 0
            let duration = min(max((item["duration"] as? NSNumber)?.doubleValue ?? defaultDuration, 0.01), 10)
            guard time >= 0, time <= AudioDriver.maxSoundSeconds else {
                return .failure(.init(message: "Note \(index): time is seconds from the start, 0…\(Int(AudioDriver.maxSoundSeconds))"))
            }
            var note = Synth.Note(midi: 60, time: time, duration: duration, instrument: instrument,
                                  volume: min(max((item["volume"] as? NSNumber)?.doubleValue ?? defaultVolume, 0), 1), drum: nil)
            if instrument == "drums" {
                if let name = raw as? String, ["kick", "snare", "hat", "clap", "tom"].contains(name) {
                    note.drum = name
                } else if let number = (raw as? NSNumber)?.intValue, let name = drumNumbers[number] {
                    note.drum = name
                } else {
                    return .failure(.init(message: "Note \(index): drums play \"kick\", \"snare\", \"hat\", \"clap\" or \"tom\""))
                }
            } else if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                note.midi = number.doubleValue
            } else if let name = raw as? String, let midi = Synth.midi(name) {
                note.midi = midi
            } else {
                return .failure(.init(message: "Note \(index): note is a name like \"C4\", \"F#3\", \"Bb5\" or a MIDI number (60 is middle C)"))
            }
            notes.append(note)
        }
        return .success(notes)
    }
}

extension JSXRuntime {
    /// Runs an audio command; `done` gets what the JS promise resolves to.
    func handleAudioCommand(_ name: String, _ args: [String: Any], done: @escaping (Any) -> Void) {
        let audio = audioDriver
        let id = (args["id"] as? NSNumber)?.intValue ?? 0
        let denied = { (message: String) in done(["__swiftjsxDenied": message]) }
        func number(_ key: String, _ fallback: Double) -> Double { (args[key] as? NSNumber)?.doubleValue ?? fallback }
        switch name {
        case "soundPreload":
            let sources = args["sources"] as? [String] ?? []
            Task { done(["failed": await audio.preload(sources)]) }
        case "soundPlay":
            audio.play(id: id, source: args["source"] as? String ?? "", options: args) { result in
                switch result {
                case .success(let how): done(how)
                case .failure(let error): denied(error.message)
                }
            }
        case "notesPlay":
            switch AudioCommands.notes(args) {
            case .failure(let error): denied(error.message)
            case .success(let notes): audio.playNotes(id: id, notes: notes, options: args) { done($0) }
            }
        case "soundStop":
            audio.stop(id: args["id"] == nil ? nil : id)
            done(NSNull())
        case "soundVolume":
            audio.setVolume(id: id, Float(number("volume", 1)))
            done(NSNull())
        case "musicPlay":
            Task {
                do {
                    try await audio.playMusic(args["source"] as? String ?? "", volume: Float(number("volume", 1)),
                                              loop: args["loop"] as? Bool ?? true, fade: number("fade", 1),
                                              background: args["background"] as? Bool ?? false)
                    done(NSNull())
                } catch { denied(AudioDriver.message(error)) }
            }
        case "musicStop":
            audio.stopMusic(fade: number("fade", 1))
            done(NSNull())
        case "musicVolume":
            audio.musicVolume(Float(number("volume", 1)), fade: number("fade", 0.3))
            done(NSNull())
        case "micStart", "recordStart":
            Task {
                guard await AudioDriver.microphoneAllowed() else {
                    return denied("The microphone is off for this app: turn it on in Settings › Privacy › Microphone")
                }
                do {
                    if name == "micStart" { try audio.startMeter(id) } else { try audio.startRecording() }
                    done(true)
                } catch { denied(AudioDriver.message(error)) }
            }
        case "micStop":
            audio.stopMeter(id)
            done(NSNull())
        case "recordStop":
            do { done(try audio.stopRecording()) } catch { denied(AudioDriver.message(error)) }
        case "listenStart":
            #if canImport(Speech)
            Task {
                guard await AudioDriver.microphoneAllowed() else {
                    return denied("The microphone is off for this app: turn it on in Settings › Privacy › Microphone")
                }
                guard await AudioDriver.speechAllowed() else {
                    return denied("Speech recognition is off for this app: turn it on in Settings › Privacy › Speech Recognition")
                }
                do {
                    try audio.startListening(id: id, language: args["language"] as? String)
                    done(true)
                } catch { denied(AudioDriver.message(error)) }
            }
            #else
            denied("Speech recognition isn't available here")
            #endif
        case "listenStop":
            #if canImport(Speech)
            audio.stopListening()
            #endif
            done(NSNull())
        default:
            done(NSNull())
        }
    }
}
