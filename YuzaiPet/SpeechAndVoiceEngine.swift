import AVFoundation
import Foundation
import Speech

/// Unified iOS Speech Input ("Hear": Cloud ASR /audio/transcriptions + Apple offline SFSpeechRecognizer)
/// & Speech Output ("Speak": Cloud TTS /audio/speech + Apple AVSpeechSynthesizer with emotion prosody).
/// Strictly releases AVAudioEngine & microphone when app backgrounds (App Store compliance).
@MainActor
final class SpeechAndVoiceEngine: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    @Published var isListening: Bool = false
    @Published var isSpeaking: Bool = false
    @Published var liveTranscript: String = ""
    @Published var lastError: String? = nil

    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))

    // Cloud ASR WAV capture buffer
    private var isRecordingForCloudAsr = false
    private var recordedPcm16 = Data()
    private var onFinalTranscript: ((String) -> Void)?
    var onSpeakingChanged: ((Bool) -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: - Endpoint Normalization (1:1 Android /v1~/vN Rule)

    static func resolveAsrEndpoint(_ rawBaseUrl: String) -> String {
        let clean = rawBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !clean.isEmpty else { return "" }
        let lower = clean.lowercased()
        if lower.hasSuffix("/audio/transcriptions") { return clean }
        if lower.hasSuffix("/chat/completions") {
            return String(clean.dropLast("/chat/completions".count)) + "/audio/transcriptions"
        }
        if clean.range(of: #"/v\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return "\(clean)/audio/transcriptions"
        }
        return "\(clean)/v1/audio/transcriptions"
    }

    static func resolveTtsEndpoint(_ rawBaseUrl: String) -> String {
        let clean = rawBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !clean.isEmpty else { return "" }
        let lower = clean.lowercased()
        if lower.hasSuffix("/audio/speech") { return clean }
        if lower.hasSuffix("/chat/completions") {
            return String(clean.dropLast("/chat/completions".count)) + "/audio/speech"
        }
        if clean.range(of: #"/v\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return "\(clean)/audio/speech"
        }
        return "\(clean)/v1/audio/speech"
    }

    // MARK: - Speech Output (Speak)

    static func sanitizeForSpeech(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: #"[*#`~_<>\[\]]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(stripped.prefix(240))
    }

    func speak(_ rawText: String, config: YuzaiPetConfig, emotion: PetEmotion = .neutral) {
        guard config.voiceEnabled else { return }
        let clean = Self.sanitizeForSpeech(rawText)
        guard !clean.isEmpty else { return }
        stopSpeaking()

        if config.voiceMode == .cloudTts,
           !config.effectiveCloudTtsEndpoint.isEmpty,
           !config.effectiveCloudTtsApiKey.isEmpty {
            Task {
                do {
                    let mp3Data = try await fetchCloudTtsMp3(text: clean, config: config, emotion: emotion)
                    playMp3Data(mp3Data)
                } catch {
                    self.lastError = "云端音色失败，已回退本机语音：\(error.localizedDescription)"
                    self.speakWithSystemTts(clean, config: config, emotion: emotion)
                }
            }
        } else {
            speakWithSystemTts(clean, config: config, emotion: emotion)
        }
    }

    func stopSpeaking() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        if let player = audioPlayer, player.isPlaying {
            player.stop()
        }
        audioPlayer = nil
        if isSpeaking {
            isSpeaking = false
            onSpeakingChanged?(false)
        }
    }

    private func modulatedRateAndPitch(config: YuzaiPetConfig, emotion: PetEmotion) -> (Float, Float) {
        var rate = config.voiceRate
        var pitch = config.voicePitch
        switch emotion {
        case .happy, .proud: rate += 0.05; pitch += 0.07
        case .surprised: rate += 0.08; pitch += 0.10
        case .shy: rate -= 0.04; pitch += 0.05
        case .sleepy, .comfort: rate -= 0.10; pitch -= 0.04
        case .curious, .neutral: break
        }
        return (min(max(rate, 0.70), 1.50), min(max(pitch, 0.70), 1.60))
    }

    private func speakWithSystemTts(_ text: String, config: YuzaiPetConfig, emotion: PetEmotion) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
        try? session.setActive(true)

        let (rateScale, pitch) = modulatedRateAndPitch(config: config, emotion: emotion)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        // Map Android 1.0 rate scale cleanly onto iOS AVSpeechUtteranceDefaultSpeechRate (~0.5)
        utterance.rate = min(max(AVSpeechUtteranceDefaultSpeechRate * rateScale, 0.32), 0.65)
        utterance.pitchMultiplier = min(max(pitch, 0.7), 1.6)
        isSpeaking = true
        onSpeakingChanged?(true)
        synthesizer.speak(utterance)
    }

    private func fetchCloudTtsMp3(text: String, config: YuzaiPetConfig, emotion: PetEmotion) async throws -> Data {
        let endpoint = Self.resolveTtsEndpoint(config.effectiveCloudTtsEndpoint)
        guard let url = URL(string: endpoint), endpoint.lowercased().hasPrefix("https://") else {
            throw NSError(domain: "CloudTTS", code: 400, userInfo: [NSLocalizedDescriptionKey: "云端 TTS 地址无效"])
        }
        let (speed, _) = modulatedRateAndPitch(config: config, emotion: emotion)
        let payload: [String: Any] = [
            "model": config.cloudTtsModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "tts-1" : config.cloudTtsModel,
            "input": String(text.prefix(260)),
            "voice": config.cloudTtsVoiceId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "alloy" : config.cloudTtsVoiceId,
            "response_format": "mp3",
            "speed": Double(speed),
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(config.effectiveCloudTtsApiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code), data.count > 128 else {
            throw NSError(domain: "CloudTTS", code: code, userInfo: [NSLocalizedDescriptionKey: "HTTP \(code)"])
        }
        return data
    }

    private func playMp3Data(_ data: Data) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers])
        try? session.setActive(true)
        do {
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            audioPlayer = player
            isSpeaking = true
            onSpeakingChanged?(true)
            player.play()
        } catch {
            isSpeaking = false
            onSpeakingChanged?(false)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
            self.onSpeakingChanged?(false)
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isSpeaking = false
            self.onSpeakingChanged?(false)
        }
    }

    // MARK: - Speech Input (Hear — Foreground Only)

    func startListening(config: YuzaiPetConfig, onResult: @escaping (String) -> Void) {
        if isListening {
            stopListening(config: config)
            return
        }
        stopSpeaking()
        onFinalTranscript = onResult
        liveTranscript = ""
        lastError = nil

        let useCloud = config.preferCloudAsr
            && !config.effectiveAsrEndpoint.isEmpty
            && !config.effectiveAsrApiKey.isEmpty

        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                guard granted else {
                    self.lastError = "请在系统设置中允许「鱼仔桌宠」使用麦克风。"
                    return
                }
                if useCloud {
                    self.beginCloudWavRecording()
                } else {
                    self.requestAppleSpeechAndBegin()
                }
            }
        }
    }

    func stopListening(config: YuzaiPetConfig? = nil) {
        guard isListening else { return }
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        isListening = false

        if isRecordingForCloudAsr {
            isRecordingForCloudAsr = false
            let captured = recordedPcm16
            recordedPcm16 = Data()
            if let cfg = config, captured.count >= 8000 {
                liveTranscript = "云端听写识别中..."
                Task {
                    do {
                        let text = try await uploadCloudAsrWav(pcm16: captured, config: cfg)
                        self.liveTranscript = text
                        if !text.isEmpty { self.onFinalTranscript?(text) }
                    } catch {
                        self.lastError = "云端听写失败：\(error.localizedDescription)"
                        self.liveTranscript = ""
                    }
                }
            } else {
                liveTranscript = ""
            }
        } else {
            recognitionRequest?.endAudio()
            recognitionTask?.finish()
            recognitionRequest = nil
            recognitionTask = nil
            let final = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            if !final.isEmpty {
                onFinalTranscript?(final)
            }
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Strict background compliance: immediately release microphone when leaving foreground.
    func releaseMicOnBackground() {
        guard isListening else { return }
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        isRecordingForCloudAsr = false
        recordedPcm16 = Data()
        isListening = false
    }

    private func requestAppleSpeechAndBegin() {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                guard status == .authorized else {
                    self.lastError = "请在系统设置中允许「语音识别」权限，或在 AI 设置里配置云端听写。"
                    return
                }
                self.beginAppleNativeRecognition()
            }
        }
    }

    private func beginAppleNativeRecognition() {
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            lastError = "当前设备语音识别暂不可用"
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition {
                req.requiresOnDeviceRecognition = false // allow seamless offline+online
            }
            recognitionRequest = req

            let input = audioEngine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak req] buffer, _ in
                req?.append(buffer)
            }

            audioEngine.prepare()
            try audioEngine.start()
            isListening = true
            liveTranscript = "正在倾听..."

            recognitionTask = recognizer.recognitionTask(with: req) { [weak self] result, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let res = result {
                        self.liveTranscript = res.bestTranscription.formattedString
                    }
                    if error != nil {
                        self.releaseMicOnBackground()
                    }
                }
            }
        } catch {
            lastError = "启动语音输入失败：\(error.localizedDescription)"
            releaseMicOnBackground()
        }
    }

    private func beginCloudWavRecording() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try session.setActive(true)

            let input = audioEngine.inputNode
            let inputFormat = input.outputFormat(forBus: 0)
            guard let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
                  let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
                requestAppleSpeechAndBegin()
                return
            }

            recordedPcm16 = Data()
            isRecordingForCloudAsr = true
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
                guard let self else { return }
                let ratio = 16000.0 / inputFormat.sampleRate
                let outFrames = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
                guard let outBuf = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outFrames) else { return }
                var err: NSError?
                var didProvide = false
                converter.convert(to: outBuf, error: &err) { _, outStatus in
                    if didProvide {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    didProvide = true
                    outStatus.pointee = .haveData
                    return buffer
                }
                if err == nil, let ch = outBuf.int16ChannelData {
                    let bytes = Int(outBuf.frameLength) * 2
                    let chunk = Data(bytes: ch[0], count: bytes)
                    Task { @MainActor in
                        if self.recordedPcm16.count < 16000 * 2 * 20 {
                            self.recordedPcm16.append(chunk)
                        }
                    }
                }
            }

            audioEngine.prepare()
            try audioEngine.start()
            isListening = true
            liveTranscript = "云端听写录音中，说完再点一次停止..."
        } catch {
            isRecordingForCloudAsr = false
            requestAppleSpeechAndBegin()
        }
    }

    private func uploadCloudAsrWav(pcm16: Data, config: YuzaiPetConfig) async throws -> String {
        let endpoint = Self.resolveAsrEndpoint(config.effectiveAsrEndpoint)
        guard let url = URL(string: endpoint), endpoint.lowercased().hasPrefix("https://") else {
            throw NSError(domain: "CloudASR", code: 400, userInfo: [NSLocalizedDescriptionKey: "云端听写地址无效"])
        }
        let wav = buildWav(pcm16: pcm16, sampleRate: 16000, channels: 1)
        let boundary = "----YuzaiAsrBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        var body = Data()

        let model = config.asrModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "whisper-1" : config.asrModel
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\n\(model)\r\n".utf8))
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"language\"\r\n\r\nzh\r\n".utf8))
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("Bearer \(config.effectiveAsrApiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw NSError(domain: "CloudASR", code: code, userInfo: [NSLocalizedDescriptionKey: "HTTP \(code)"])
        }
        let raw = String(data: data, encoding: .utf8) ?? ""
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let text = json["text"] as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func buildWav(pcm16: Data, sampleRate: UInt32, channels: UInt16) -> Data {
        var d = Data()
        let byteRate = sampleRate * UInt32(channels) * 2
        let blockAlign = channels * 2
        let dataSize = UInt32(pcm16.count)
        let chunkSize = 36 + dataSize

        func le32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func le16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }

        d.append(Data("RIFF".utf8)); le32(chunkSize)
        d.append(Data("WAVE".utf8))
        d.append(Data("fmt ".utf8)); le32(16); le16(1); le16(channels); le32(sampleRate); le32(byteRate); le16(blockAlign); le16(16)
        d.append(Data("data".utf8)); le32(dataSize)
        d.append(pcm16)
        return d
    }
}
