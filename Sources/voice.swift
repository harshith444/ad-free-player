import AVFoundation
import Speech

// Used by both the Mac app and the iPhone app.

/// Turns what you say into words. Apple's own speech recognition does the listening.
final class Voice {
    private(set) var on = false
    /// True while the system may be asking you to allow the microphone.
    private(set) var asking = false
    /// True when the microphone is about to open, false when it has closed.
    var changed: ((Bool) -> Void)?
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var timer: Timer?
    private var turn = 0, words = "", open = false
    private var done: ((String?, String) -> Void)?

    /// `heard` gets the words so far. `done` gets the final words, or nil and what went wrong.
    /// `hints` are names that are likely to be said. `file` is a recording to use instead of the microphone.
    func listen(hints: [String] = [], file: URL? = nil, heard: @escaping (String) -> Void, done: @escaping (String?, String) -> Void) {
        cancel()
        turn += 1
        let n = turn
        on = true; asking = true; words = ""; self.done = done
        SFSpeechRecognizer.requestAuthorization { [weak self] s in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.turn == n else { return }
                guard s == .authorized else { self.finish(nil, Voice.settings("Speech Recognition")); return }
                if file != nil { self.begin(n, hints, file, heard); return }
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] ok in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.turn == n else { return }
                        if ok { self.begin(n, hints, nil, heard) } else { self.finish(nil, Voice.settings("Microphone")) }
                    }
                }
            }
        }
    }
    /// Stops listening and uses the words heard so far.
    func stop() { if on { words.isEmpty ? finish(nil, "Didn't hear anything. Try again.") : finish(words, "") } }
    /// Stops listening and forgets the words.
    func cancel() { done = nil; if on { finish(nil, "") } }

    private static func settings(_ what: String) -> String {
        #if os(iOS)
        return "Allow \(what) for Hell NO in the iPhone's Settings."
        #else
        return "Allow it in System Settings > Privacy & Security > \(what)"
        #endif
    }
    private var ears: SFSpeechRecognizer?
    private func begin(_ n: Int, _ hints: [String], _ file: URL?, _ heard: @escaping (String) -> Void, tries: Int = 0) {
        // Indian English writes Telugu and Hindi names in English letters, the way songs are listed.
        if tries == 0 { ears = SFSpeechRecognizer(locale: Locale(identifier: "en-IN")) ?? SFSpeechRecognizer() }
        // The first time, it says "not available" for a moment.
        if let r = ears, !r.isAvailable, tries < 15 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in if let self, self.turn == n { self.begin(n, hints, file, heard, tries: tries + 1) } }
            return
        }
        guard let r = ears, r.isAvailable else {
            finish(nil, "Voice search isn't available now. Check your internet."); return
        }
        let q = SFSpeechAudioBufferRecognitionRequest()
        q.shouldReportPartialResults = true
        q.taskHint = .search
        q.contextualStrings = Array(hints.prefix(100))
        request = q
        if file == nil { open = true; changed?(true) }
        do { if let file { try read(file, into: q) } else { try hear(into: q) } }
        catch { log("voice: \(error.localizedDescription)"); finish(nil, "Couldn't use the microphone. Is one connected?"); return }
        settled()
        wait(file == nil ? 7 : 20)
        task = r.recognitionTask(with: q) { [weak self] result, error in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.turn == n, self.on else { return }
                if let t = result?.bestTranscription.formattedString, !t.isEmpty, t != self.words {
                    self.words = t
                    heard(t)
                    if file == nil { self.wait(1.4) }   // a short silence means you are done
                }
                if let e = error { log("voice: \((e as NSError).domain) \((e as NSError).code) \(e.localizedDescription)")
                    // 1110 is silence. Anything else is a fault, not you.
                    if self.words.isEmpty, (e as NSError).code != 1110 { self.finish(nil, "Voice search didn't work. Try again.") } else { self.stop() }
                } else if result?.isFinal == true { self.stop() }
            }
        }
    }
    private func settled() { let n = turn; DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in if let self, self.turn == n { self.asking = false } } }
    private func wait(_ s: Double) {
        timer?.invalidate()
        let t = Timer(timeInterval: s, repeats: false) { [weak self] _ in self?.stop() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    private func hear(into q: SFSpeechAudioBufferRecognitionRequest) throws {
        #if os(iOS)
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .default, policy: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try s.setActive(true)
        #endif
        let e = AVAudioEngine(), f = e.inputNode.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
        engine = e
        e.inputNode.installTap(onBus: 0, bufferSize: 2048, format: f) { b, _ in q.append(b) }
        e.prepare()
        try e.start()
    }
    private func read(_ file: URL, into q: SFSpeechAudioBufferRecognitionRequest) throws {
        let f = try AVAudioFile(forReading: file)
        while f.framePosition < f.length, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 8192) { try f.read(into: b); q.append(b) }
        q.endAudio()
    }
    private func finish(_ w: String?, _ problem: String) {
        turn += 1; on = false
        settled()
        timer?.invalidate(); timer = nil
        if let e = engine { e.inputNode.removeTap(onBus: 0); e.stop() }
        engine = nil
        request?.endAudio(); request = nil
        task?.cancel(); task = nil
        if open { open = false; changed?(false) }
        let d = done
        done = nil
        d?(w, problem)
    }
}
