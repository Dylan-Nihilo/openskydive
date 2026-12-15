import AVFoundation
import Speech

// Speech can revise its partial transcript. Never dispatch a partial click or keystroke.
struct Transcript {
    private var consumed = ""
    private var previous = ""

    mutating func suffix(of full: String) -> String {
        let remainder: Substring
        if full.hasPrefix(consumed) {
            remainder = full.dropFirst(consumed.count)
        } else {
            remainder = full.dropFirst(min(full.count, consumed.count))
        }
        previous = full
        return String(remainder).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }
    mutating func commit() { consumed = previous }

    static func stop(_ phrase: String) -> Bool {
        let lower = phrase.lowercased()
        if lower.hasPrefix("输入") || lower.hasPrefix("type ") { return false }
        return Command.stopWords.contains {
            lower == $0 || lower.hasSuffix(" " + $0)
                || ($0.count >= 2 && lower.hasSuffix($0) && $0.first?.isASCII == false)
        }
    }
}

@MainActor
final class Voice {
    private var engine: AVAudioEngine?
    private var recognition: SFSpeechRecognitionTask?
    private var utterance: Task<Void, Never>?
    private var idle: Task<Void, Never>?
    private var generation = 0
    private var transcript = Transcript()
    var partial: (String) -> Void = { _ in }
    var command: (String) -> Void = { _ in }
    var ended: (String) -> Void = { _ in }

    func start(locale: String) async throws {
        let token = generation
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)),
            recognizer.supportsOnDeviceRecognition
        else {
            throw CueError(L("请下载所选语言的本机听写资源，或使用文字。", "Install on-device dictation for this language, or type."))
        }
        let auth = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard token == generation else { return }
        guard auth == .authorized, await AVCaptureDevice.requestAccess(for: .audio) else {
            throw CueError(L("请在系统设置中允许麦克风与语音识别。", "Allow microphone and speech recognition in System Settings."))
        }
        guard token == generation else { return }
        let audio = AVAudioEngine()
        let input = audio.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw CueError(L("找不到可用的麦克风。", "No input device available."))
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine = audio
        try audio.start()
        resetTimeout()
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                if let result { self.receive(result.bestTranscription.formattedString, final: result.isFinal) }
                if error != nil || result?.isFinal == true {
                    self.stop()
                    self.ended(error == nil ? "" : L("语音已结束，点麦克风重试。", "Voice ended. Click the mic to retry."))
                }
            }
        }
    }

    private func resetTimeout() {
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, let self else { return }
            self.stop()
            self.ended(L("静音 30 秒，麦克风已关闭。", "Mic off after 30 seconds of silence."))
        }
    }

    private func receive(_ full: String, final: Bool) {
        resetTimeout()
        utterance?.cancel()
        let phrase = transcript.suffix(of: full)
        guard !phrase.isEmpty else { return }
        if Transcript.stop(phrase) {
            command("stop")
            return
        }
        partial(phrase)
        if final {
            transcript.commit()
            command(phrase)
            return
        }
        utterance = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            self.transcript.commit()
            self.command(phrase)
        }
    }

    func stop() {
        generation += 1
        idle?.cancel()
        utterance?.cancel()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        recognition?.cancel()
        recognition = nil
        transcript = Transcript()
    }
}
