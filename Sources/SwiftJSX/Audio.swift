import AVFoundation
import Foundation
#if canImport(Speech)
import Speech
#endif
import SwiftJSXNodeAPI

/// Sound for one runtime: effects, notes and files on a pool of voices, one
/// music track, and the microphone (a live level and pitch, recording, and
/// speech recognition).
///
/// Sounds follow the silent switch and mix with other apps' audio (an
/// ambient session) until the microphone is on, or one is to go on with the
/// phone locked (`background: true`).
@MainActor
final class AudioDriver {
    /// Why a guest may not load `url` (nil: it may).
    var refusal: (URL) -> String? = { _ in nil }
    /// A shared value's new value (the mic's level).
    var push: (Int, [String: Any]) -> Void = { _, _ in }
    /// An event for JS (`speechResult`).
    var emit: (String, Any) -> Void = { _, _ in }

    nonisolated static let maxSoundSeconds = 120.0
    nonisolated static let maxRecordingSeconds = 600.0

    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: Synth.rate, channels: 2)!
    private var voices: [Voice] = []
    private var music: Music?
    private var clips: [String: Clip] = [:]
    private var clipOrder: [String] = []
    private var loading: [String: Task<Clip, Error>] = [:]
    private var observers: [NSObjectProtocol] = []
    private var closed = false

    private final class Voice {
        let player = AVAudioPlayerNode()
        var id: Int?
        var started = Date.distantPast
        /// Stopped on purpose (stop, or taken for a new sound): ends as "stopped".
        var cut = false
        /// What a looping sound repeats: it starts again after a call or a new route.
        var loop: AVAudioPCMBuffer?
        /// Told how the sound ended.
        var done: ((String) -> Void)?
        /// Goes on when the phone is locked (`background: true`).
        var background = false
    }

    /// A decoded sound: stereo at `Synth.rate`.
    struct Clip {
        var left: [Float]
        var right: [Float]
        var seconds: Double { Double(left.count) / Synth.rate }
        init(mono: [Float]) { left = mono; right = mono }
        init(left: [Float], right: [Float]) { self.left = left; self.right = right }
    }

    struct AudioError: Error { var message: String }

    init() {}

    func close() {
        closed = true
        for voice in voices { voice.player.stop() }
        music?.stop()
        music = nil
        input?.stop()
        input = nil
        engine.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        for task in loading.values { task.cancel() }
    }

    // MARK: Sounds

    /// Decodes `sources` ahead of time; the ones that failed, with why.
    func preload(_ sources: [String]) async -> [[String: String]] {
        var failed: [[String: String]] = []
        for source in sources {
            do { _ = try await clip(source) } catch { failed.append(["source": source, "error": Self.message(error)]) }
        }
        return failed
    }

    /// Plays `source` on a free voice (the oldest is cut off when all 16 are
    /// busy); `done` gets "finished" or "stopped".
    func play(id: Int, source: String, options: [String: Any], done: @escaping (Result<String, AudioError>) -> Void) {
        Task {
            do {
                let clip = try await clip(source)
                start(id: id, clip: clip, options: options) { done(.success($0)) }
            } catch {
                done(.failure(AudioError(message: Self.message(error))))
            }
        }
    }

    /// Plays notes rendered into one sound.
    func playNotes(id: Int, notes: [Synth.Note], options: [String: Any], done: @escaping (String) -> Void) {
        let samples = Synth.notes(notes)
        start(id: id, clip: Clip(mono: samples), options: options, done: done)
    }

    func stop(id: Int?) {
        for voice in voices where voice.id != nil && (id == nil || voice.id == id) { cut(voice) }
    }

    private func cut(_ voice: Voice) {
        guard voice.id != nil else { return }
        voice.cut = true
        voice.loop = nil
        voice.background = false
        voice.player.stop()
    }

    func setVolume(id: Int, _ volume: Float) {
        for voice in voices where voice.id == id { voice.player.volume = volume }
    }

    private func start(id: Int, clip: Clip, options: [String: Any], done: @escaping (String) -> Void) {
        let background = options["background"] as? Bool ?? false
        guard !closed, ensureEngine(background: background) else { return done("stopped") }
        let pitch = (options["pitch"] as? NSNumber)?.doubleValue ?? 1
        guard let buffer = buffer(clip, pitch: min(max(pitch, 0.25), 4)) else { return done("stopped") }
        let voice = freeVoice()
        cut(voice)  // the voice we took: its old sound ends ("stopped")
        voice.id = id
        voice.cut = false
        voice.started = Date()
        voice.background = background
        voice.player.volume = Float((options["volume"] as? NSNumber)?.doubleValue ?? 1)
        voice.player.pan = Float(min(max((options["pan"] as? NSNumber)?.doubleValue ?? 0, -1), 1))
        let loop = options["loop"] as? Bool ?? false
        voice.loop = loop ? buffer : nil
        voice.done = done
        schedule(buffer, on: voice, id: id)
        // Nothing to play on right now (a call): a loop goes on after it; anything else is over.
        if !startPlayer(voice.player), !loop { cut(voice) }
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, on voice: Voice, id: Int) {
        let done = UncheckedSendable(voice.done)
        voice.player.scheduleBuffer(buffer, at: nil, options: voice.loop == nil ? [] : [.loops], completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { done.value?("stopped"); return }
                    // A loop that a call or a new route stopped isn't over: `resumeLoops` goes on with it.
                    if let voice = self.voices.first(where: { $0.id == id }), voice.loop != nil, !voice.cut { return }
                    done.value?(self.ended(id))
                }
            }
        }
    }

    /// Plays `player`, starting the engine over once if it had stopped underneath.
    @discardableResult
    private func startPlayer(_ player: AVAudioPlayerNode) -> Bool {
        if engine.isRunning, swiftjsx_audio_play(player) { return true }
        engine.stop()
        guard ensureEngine() else { return false }
        resumeLoops(except: player)
        return swiftjsx_audio_play(player)
    }

    /// What was looping, again: the engine stopped, and with it every player.
    private func resumeLoops(except player: AVAudioPlayerNode? = nil) {
        for voice in voices where voice.player !== player {
            guard let id = voice.id, let loop = voice.loop else { continue }
            voice.player.stop()
            schedule(loop, on: voice, id: id)
            _ = swiftjsx_audio_play(voice.player)
        }
        music?.resume(except: player)
    }

    /// How sound `id` ended, freeing its voice.
    private func ended(_ id: Int) -> String {
        guard let voice = voices.first(where: { $0.id == id }) else { return "stopped" }
        // A voice taken for a new sound already has the new id.
        voice.id = nil
        voice.done = nil
        voice.loop = nil
        voice.background = false
        defer { voice.cut = false }
        return voice.cut ? "stopped" : "finished"
    }

    private func freeVoice() -> Voice {
        if let free = voices.first(where: { $0.id == nil }) { return free }
        if voices.count < 16 {
            let voice = Voice()
            engine.attach(voice.player)
            engine.connect(voice.player, to: engine.mainMixerNode, format: format)
            voices.append(voice)
            return voice
        }
        return voices.min { $0.started < $1.started }!
    }

    private func buffer(_ clip: Clip, pitch: Double) -> AVAudioPCMBuffer? {
        let left = Synth.resample(clip.left, rate: pitch), right = clip.right == clip.left ? left : Synth.resample(clip.right, rate: pitch)
        guard !left.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(left.count)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(left.count)
        left.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: left.count) }
        right.withUnsafeBufferPointer { buffer.floatChannelData![1].update(from: $0.baseAddress!, count: min(right.count, left.count)) }
        return buffer
    }

    /// The engine, running. `background`: for a sound that goes on when the phone is locked.
    @discardableResult
    private func ensureEngine(background: Bool = false) -> Bool {
        observe()
        prepareSession(background: background)
        if engine.isRunning { return true }
        _ = engine.mainMixerNode
        engine.prepare()
        do {
            try engine.start()
            return true
        } catch {
            print("[swiftjsx] audio engine didn't start: \(error.localizedDescription)")
            return false
        }
    }

    /// Sounds follow the silent switch and stop when the phone is locked, unless one that's
    /// playing asked not to (`background: true`: white noise, a meditation). The
    /// microphone sets its own session.
    private func prepareSession(background: Bool = false) {
        #if os(iOS)
        guard input == nil else { return }
        let session = AVAudioSession.sharedInstance()
        let keepsPlaying = background || music?.background == true || voices.contains { $0.id != nil && $0.background }
        let category: AVAudioSession.Category = keepsPlaying ? .playback : .ambient
        if session.category != category { try? session.setCategory(category, options: [.mixWithOthers]) }
        try? session.setActive(true)
        #endif
    }

    private func observe() {
        guard observers.isEmpty else { return }
        // A route change (headphones) stops the engine: start it again.
        observers.append(NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartAfterChange() }
        })
        #if os(iOS)
        // So does a call or an alarm: go on once it's over.
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            guard kind == .ended else { return }
            MainActor.assumeIsolated { self?.restartAfterChange() }
        })
        #endif
    }

    /// Starts the engine again, with what was looping. Sounds that were just playing end.
    private func restartAfterChange() {
        guard !closed else { return }
        for voice in voices { voice.player.stop() }
        if input != nil { installTap() }
        guard ensureEngine() else { return }
        resumeLoops()
    }

    /// A sound by source: an effect or ambient name, an http(s) URL (the
    /// guest's network policy decides) or a `data:` URL (a recording).
    func clip(_ source: String) async throws -> Clip {
        if let cached = clips[source] { return cached }
        if let effect = Synth.effect(source) { return remember(source, Clip(mono: effect)) }
        if source.hasPrefix("sfx:") || source.hasPrefix("song:") {
            guard let samples = await Task.detached(operation: { Synth.generated(source) }).value else {
                throw AudioError(message: "Couldn't read that \(source.hasPrefix("sfx:") ? "sound effect" : "song")")
            }
            return remember(source, Clip(mono: samples))
        }
        if let ambient = Synth.ambient(source) { return remember(source, Clip(mono: ambient)) }
        guard let url = URL(string: source), let scheme = url.scheme?.lowercased(), ["http", "https", "data"].contains(scheme) else {
            throw AudioError(message: "Unknown sound \"\(source.prefix(60))\": use a built-in (\(Synth.effects.joined(separator: ", ")); ambient: \(Synth.ambients.joined(separator: ", "))), an https URL or a recording's data: URL")
        }
        if let refusal = refusal(url) { throw AudioError(message: refusal) }
        if let pending = loading[source] { return try await pending.value }
        let task = Task.detached { () throws -> Clip in try await Self.decode(url) }
        loading[source] = task
        defer { loading[source] = nil }
        return remember(source, try await task.value)
    }

    private func remember(_ key: String, _ clip: Clip) -> Clip {
        clips[key] = clip
        clipOrder.removeAll { $0 == key }
        clipOrder.append(key)
        // Keep about 2 minutes of decoded sound per runtime.
        while clips.values.reduce(0, { $0 + $1.seconds }) > 120, clipOrder.count > 1 {
            clips[clipOrder.removeFirst()] = nil
        }
        return clip
    }

    nonisolated static func decode(_ url: URL) async throws -> Clip {
        let data: Data
        let mime: String
        if url.scheme == "data" {
            let string = url.absoluteString
            guard let comma = string.firstIndex(of: ","), let decoded = Data(base64Encoded: String(string[string.index(after: comma)...])) else {
                throw AudioError(message: "That data: URL isn't base64 audio")
            }
            mime = String(string[string.index(string.startIndex, offsetBy: 5)..<comma])
            data = decoded
        } else {
            let (body, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw AudioError(message: "\(url.host() ?? "The server") answered \(http.statusCode) for \(url.lastPathComponent)")
            }
            data = body
            mime = response.mimeType ?? ""
        }
        let ext = mime.contains("wav") ? "wav" : mime.contains("mpeg") || url.pathExtension == "mp3" ? "mp3"
            : mime.contains("aiff") ? "aiff" : url.pathExtension.isEmpty ? "m4a" : url.pathExtension
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("swiftjsx-sound-\(UUID().uuidString).\(ext)")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let audio: AVAudioFile
        do { audio = try AVAudioFile(forReading: file) } catch {
            throw AudioError(message: "Couldn't decode \(url.scheme == "data" ? "the recording" : url.lastPathComponent) as audio (mp3, m4a, wav, aiff or caf)")
        }
        let seconds = Double(audio.length) / audio.processingFormat.sampleRate
        guard seconds <= maxSoundSeconds else {
            throw AudioError(message: "\(url.lastPathComponent) is \(Int(seconds)) s: sounds are up to \(Int(maxSoundSeconds)) s (use useMusic for longer tracks)")
        }
        guard let source = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 8192) else {
            throw AudioError(message: "Couldn't decode \(url.lastPathComponent)")
        }
        let reader = UncheckedSendable(audio)
        let target = AVAudioFormat(standardFormatWithSampleRate: Synth.rate, channels: 2)!
        guard let converter = AVAudioConverter(from: audio.processingFormat, to: target),
              let chunk = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 16_384) else {
            throw AudioError(message: "Couldn't convert \(url.lastPathComponent)")
        }
        if audio.processingFormat.channelCount == 1 { converter.channelMap = [0, 0] }
        var left: [Float] = [], right: [Float] = []
        left.reserveCapacity(Int(seconds * Synth.rate) + 4096)
        right.reserveCapacity(Int(seconds * Synth.rate) + 4096)
        // Converting in chunks until the end, so the resampler's tail comes out too.
        while true {
            var error: NSError?
            // The file in pieces (one read(into:) can stop short of the end).
            let status = converter.convert(to: chunk, error: &error) { _, status in
                let file = reader.value
                guard file.framePosition < file.length, (try? file.read(into: source, frameCount: 8192)) != nil, source.frameLength > 0 else {
                    status.pointee = .endOfStream
                    return nil
                }
                status.pointee = .haveData
                return source
            }
            if let error { throw AudioError(message: "Couldn't convert \(url.lastPathComponent): \(error.localizedDescription)") }
            let n = Int(chunk.frameLength)
            left.append(contentsOf: UnsafeBufferPointer(start: chunk.floatChannelData![0], count: n))
            right.append(contentsOf: UnsafeBufferPointer(start: chunk.floatChannelData![1], count: n))
            if status == .endOfStream || status == .error || n == 0 { break }
        }
        return Clip(left: left, right: right)
    }

    nonisolated static func message(_ error: Error) -> String {
        (error as? AudioError)?.message ?? error.localizedDescription
    }

    // MARK: Music

    /// One looping track at a time: a URL (streamed, any length) or a
    /// built-in (an ambient bed, an effect). Fades in over `fade` seconds.
    func playMusic(_ source: String, volume: Float, loop: Bool, fade: Double, background: Bool = false) async throws {
        music?.stop(fade: fade)
        music = nil
        if let url = URL(string: source), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            if let refusal = refusal(url) { throw AudioError(message: refusal) }
            observe()
            prepareSession(background: background)
            let track = Music.streamed(url, loop: loop)
            track.background = background
            music = track
            track.fade(to: volume, over: fade)
        } else {
            let clip = try await clip(source)
            guard ensureEngine(background: background), let buffer = buffer(clip, pitch: 1) else { throw AudioError(message: "Audio isn't available") }
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            player.volume = 0
            player.scheduleBuffer(buffer, at: nil, options: loop ? [.loops] : [], completionHandler: nil)
            startPlayer(player)
            let track = Music.node(player, engine: engine, loop: loop ? buffer : nil)
            track.background = background
            music = track
            track.fade(to: volume, over: fade)
        }
    }

    func stopMusic(fade: Double) {
        music?.stop(fade: fade)
        music = nil
    }

    func musicVolume(_ volume: Float, fade: Double) {
        music?.fade(to: volume, over: fade)
    }

    @MainActor
    final class Music {
        private var player: AVPlayer?
        private var looper: AVPlayerLooper?
        private var node: AVAudioPlayerNode?
        private weak var engine: AVAudioEngine?
        private var ramp: Task<Void, Never>?
        private var loop: AVAudioPCMBuffer?
        /// Goes on when the phone is locked.
        var background = false

        /// Goes on after a call or a new route.
        func resume(except: AVAudioPlayerNode? = nil) {
            player?.play()
            guard let node, node !== except, let loop else { return }
            node.stop()
            node.scheduleBuffer(loop, at: nil, options: [.loops], completionHandler: nil)
            _ = swiftjsx_audio_play(node)
        }

        static func streamed(_ url: URL, loop: Bool) -> Music {
            let music = Music()
            let item = AVPlayerItem(url: url)
            if loop {
                let queue = AVQueuePlayer()
                music.looper = AVPlayerLooper(player: queue, templateItem: item)
                music.player = queue
            } else {
                music.player = AVPlayer(playerItem: item)
            }
            music.player?.volume = 0
            music.player?.play()
            return music
        }

        static func node(_ node: AVAudioPlayerNode, engine: AVAudioEngine, loop: AVAudioPCMBuffer?) -> Music {
            let music = Music()
            music.loop = loop
            music.node = node
            music.engine = engine
            return music
        }

        private var volume: Float {
            get { player?.volume ?? node?.volume ?? 0 }
            set { player?.volume = newValue; node?.volume = newValue }
        }

        func fade(to target: Float, over seconds: Double, then: (() -> Void)? = nil) {
            ramp?.cancel()
            guard seconds > 0.01 else { volume = target; then?(); return }
            let from = volume, steps = max(Int(seconds * 30), 1)
            ramp = Task { @MainActor [weak self] in
                for step in 1...steps {
                    try? await Task.sleep(for: .seconds(seconds / Double(steps)))
                    guard let self, !Task.isCancelled else { return }
                    self.volume = from + (target - from) * Float(step) / Float(steps)
                }
                then?()
            }
        }

        func stop(fade seconds: Double = 0) {
            fade(to: 0, over: seconds) { [self] in
                player?.pause()
                looper?.disableLooping()
                player = nil
                looper = nil
                if let node {
                    node.stop()
                    engine?.detach(node)
                }
                node = nil
            }
        }
    }

    // MARK: Microphone

    private var input: InputTap?
    private var meters: Set<Int> = []

    /// The microphone's permission: asks the first time.
    static func microphoneAllowed() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// Starts the mic for a level meter (shared value `id` gets `{ level,
    /// pitch, note, cents }` about 20 times a second).
    func startMeter(_ id: Int) throws {
        meters.insert(id)
        try startInput()
    }

    func stopMeter(_ id: Int) {
        meters.remove(id)
        stopInputIfIdle()
    }

    func startRecording() throws {
        try startInput()
        try input?.startRecording(maxSeconds: Self.maxRecordingSeconds)
    }

    /// The recording so far as `{ uri: "data:audio/mp4;base64,…", duration }`.
    func stopRecording() throws -> [String: Any] {
        guard let input, let (file, seconds) = input.stopRecording() else {
            throw AudioError(message: "Not recording: call startRecording() first")
        }
        defer { try? FileManager.default.removeItem(at: file); stopInputIfIdle() }
        let data = try Data(contentsOf: file)
        return ["uri": "data:audio/mp4;base64," + data.base64EncodedString(), "duration": seconds]
    }

    var isRecording: Bool { input?.isRecording ?? false }

    #if canImport(Speech)
    /// Speech recognition's permission: asks the first time.
    static func speechAllowed() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    /// Listens and transcribes: `speechResult` events `{ id, text, final }`
    /// (and `{ id, error }`). On the phone where it can, so it works offline.
    func startListening(id: Int, language: String?) throws {
        let locale = language.map(Locale.init(identifier:)) ?? Locale.current
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw AudioError(message: "Speech recognition isn't available for \(locale.identifier) right now")
        }
        try startInput()
        input?.startSpeech(recognizer: recognizer) { [weak self] text, final, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.emit("speechResult", ["id": id, "error": error, "final": true])
                } else {
                    self.emit("speechResult", ["id": id, "text": text, "final": final])
                }
                if final || error != nil { self.stopInputIfIdle() }
            }
        }
    }

    func stopListening() {
        input?.finishSpeech()
    }
    #endif

    private func startInput() throws {
        if input != nil { return }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers, .allowBluetoothHFP])
        try session.setActive(true)
        #endif
        let tap = InputTap()
        tap.level = { [weak self] value in
            DispatchQueue.main.async {
                guard let self else { return }
                for id in self.meters { self.push(id, value) }
            }
        }
        input = tap
        installTap()
        guard ensureEngine() else {
            input = nil
            throw AudioError(message: "The microphone isn't available")
        }
    }

    private func installTap() {
        guard let input else { return }
        let node = engine.inputNode
        node.removeTap(onBus: 0)
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }
        input.format = format
        _ = swiftjsx_audio_install_tap(node, 2048, format) { [input] buffer, _ in input.process(buffer) }
    }

    private func stopInputIfIdle() {
        guard let input, meters.isEmpty, !input.isRecording, !input.isListening else { return }
        engine.inputNode.removeTap(onBus: 0)
        input.stop()
        self.input = nil
        #if os(iOS)
        // Back to an ambient session; the engine picks the new route up.
        engine.stop()
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        #endif
    }
}

/// Runs on the audio input's thread: measures the level and pitch, writes
/// the recording and feeds speech recognition.
final class InputTap: @unchecked Sendable {
    private let lock = NSLock()
    var format: AVAudioFormat?
    var level: (([String: Any]) -> Void)?
    private var lastLevel = Date.distantPast
    private var file: AVAudioFile?
    private var fileURL: URL?
    private var recordedFrames: AVAudioFramePosition = 0
    private var maxFrames: AVAudioFramePosition = 0
    #if canImport(Speech)
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    #endif

    var isRecording: Bool { lock.withLock { file != nil } }
    var isListening: Bool {
        #if canImport(Speech)
        lock.withLock { task != nil }
        #else
        false
        #endif
    }

    func startRecording(maxSeconds: Double) throws {
        guard let format else { throw AudioDriver.AudioError(message: "The microphone isn't available") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("swiftjsx-recording-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: 64_000 * Int(format.channelCount),
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        lock.withLock {
            self.file = file
            fileURL = url
            recordedFrames = 0
            maxFrames = AVAudioFramePosition(maxSeconds * format.sampleRate)
        }
    }

    func stopRecording() -> (URL, Double)? {
        lock.withLock {
            guard file != nil, let fileURL, let format else { return nil }
            file = nil  // closes it
            return (fileURL, Double(recordedFrames) / format.sampleRate)
        }
    }

    #if canImport(Speech)
    func startSpeech(recognizer: SFSpeechRecognizer, result: @escaping @Sendable (String, Bool, String?) -> Void) {
        finishSpeech()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        let task = recognizer.recognitionTask(with: request) { [weak self] recognized, error in
            if let recognized {
                result(recognized.bestTranscription.formattedString, recognized.isFinal, nil)
                if recognized.isFinal { self?.clearSpeech() }
            } else if let error {
                let code = (error as NSError).code
                // 1110: nothing was said; 216/301: cancelled.
                result("", true, code == 1110 ? nil : code == 216 || code == 301 ? nil : error.localizedDescription)
                self?.clearSpeech()
            }
        }
        lock.withLock {
            self.request = request
            self.task = task
        }
    }

    /// Stops listening: the last result comes as final.
    func finishSpeech() {
        lock.withLock { request }?.endAudio()
    }

    private func clearSpeech() {
        lock.withLock {
            request = nil
            task = nil
        }
    }
    #endif

    func stop() {
        lock.withLock {
            file = nil
            #if canImport(Speech)
            task?.cancel()
            task = nil
            request = nil
            #endif
        }
    }

    func process(_ buffer: AVAudioPCMBuffer) {
        let (file, request): (AVAudioFile?, AnyObject?) = lock.withLock {
            if self.file != nil, recordedFrames >= maxFrames { self.file = nil }
            #if canImport(Speech)
            return (self.file, self.request)
            #else
            return (self.file, nil)
            #endif
        }
        if let file {
            try? file.write(from: buffer)
            lock.withLock { recordedFrames += AVAudioFramePosition(buffer.frameLength) }
        }
        #if canImport(Speech)
        (request as? SFSpeechAudioBufferRecognitionRequest)?.append(buffer)
        #endif
        guard let level, Date().timeIntervalSince(lastLevel) > 0.045, let samples = buffer.floatChannelData?[0] else { return }
        lastLevel = Date()
        let n = Int(buffer.frameLength)
        let reading = Pitch.analyze(UnsafeBufferPointer(start: samples, count: n), sampleRate: buffer.format.sampleRate)
        level(reading)
    }
}

/// Loudness and pitch of a snippet of microphone audio.
enum Pitch {
    static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// `{ level 0…1, pitch (Hz, 0 when there's no clear note), note ("A4"), cents (-50…50) }`.
    static func analyze(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) -> [String: Any] {
        let n = min(samples.count, 2048)
        guard n > 64 else { return ["level": 0, "pitch": 0, "note": "", "cents": 0] }
        var sum: Float = 0
        for i in 0..<n { sum += samples[i] * samples[i] }
        let rms = sqrt(sum / Float(n))
        let db = 20 * log10(max(rms, 1e-7))
        let level = min(max((Double(db) + 60) / 60, 0), 1)
        var pitch = 0.0
        if rms > 0.01 { pitch = detect(samples, count: n, sampleRate: sampleRate) }
        var result: [String: Any] = ["level": level, "pitch": pitch, "note": "", "cents": 0]
        if pitch > 0 {
            let midi = 69 + 12 * log2(pitch / 440)
            let nearest = Int(midi.rounded())
            result["note"] = names[((nearest % 12) + 12) % 12] + String(nearest / 12 - 1)
            result["cents"] = Int(((midi - Double(nearest)) * 100).rounded())
        }
        return result
    }

    /// The fundamental by normalized autocorrelation (60 Hz…1.5 kHz), or 0.
    static func detect(_ x: UnsafeBufferPointer<Float>, count n: Int, sampleRate: Double) -> Double {
        let minLag = Int(sampleRate / 1500), maxLag = min(Int(sampleRate / 60), n / 2)
        guard maxLag > minLag + 2 else { return 0 }
        var best = 0, bestValue: Float = 0
        var values = [Float](repeating: 0, count: maxLag + 2)
        for lag in minLag...maxLag {
            var ac: Float = 0, e1: Float = 0, e2: Float = 0
            for i in 0..<(n - lag) {
                ac += x[i] * x[i + lag]
                e1 += x[i] * x[i]
                e2 += x[i + lag] * x[i + lag]
            }
            let value = ac / max(sqrt(e1 * e2), 1e-9)
            values[lag] = value
            if value > bestValue { bestValue = value; best = lag }
        }
        guard bestValue > 0.8, best > minLag else { return 0 }
        // The first peak near the best one (octave errors pick a multiple).
        for lag in minLag...best where values[lag] > bestValue * 0.92 && values[lag] >= values[lag - 1] && values[lag] >= values[lag + 1] {
            best = lag
            break
        }
        let a = values[best - 1], b = values[best], c = values[best + 1]
        let shift = (a - c) / (2 * (a - 2 * b + c))
        let lag = Double(best) + (shift.isFinite ? Double(shift) : 0)
        return sampleRate / lag
    }
}
