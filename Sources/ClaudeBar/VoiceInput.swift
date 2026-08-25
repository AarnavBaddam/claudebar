import AVFoundation
import Speech

/// Real voice mode: tap 🎤, talk, tap ⏹ — what you said gets typed into
/// your terminal. Built on Apple's Speech framework (official API), which
/// needs the one-time Microphone and Speech Recognition permissions.
final class VoiceInput: NSObject {
    private let audioEngine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var latestTranscription = ""

    private(set) var isListening = false
    /// Set between the tap and the mic actually opening — authorization is
    /// async, so a cancel can land while we're still waiting for it.
    private var startRequested = false
    var onStateChange: ((Bool) -> Void)?

    func toggle() {
        if isListening {
            finish()
        } else {
            startRequested = true
            requestAccessAndStart()
        }
    }

    private func requestAccessAndStart() {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    NSLog("ClaudeBar: speech recognition not authorized (status \(status.rawValue))")
                    return
                }
                guard self?.startRequested == true else { return }
                self?.start()
            }
        }
    }

    private func start() {
        guard let recognizer = recognizer, recognizer.isAvailable else {
            NSLog("ClaudeBar: speech recognizer unavailable")
            return
        }

        latestTranscription = ""
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        self.request = request

        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            NSLog("ClaudeBar: microphone failed — \(error.localizedDescription)")
            input.removeTap(onBus: 0)
            return
        }

        // Keep the best transcription as it firms up; we type it on stop.
        task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            if let text = result?.bestTranscription.formattedString, !text.isEmpty {
                self?.latestTranscription = text
            }
        }

        isListening = true
        onStateChange?(true)
    }

    private func finish() {
        tearDown()

        // A short beat lets the last partial result land, then type it
        // into the terminal. No auto-submit — you read it, you send it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let text = self?.latestTranscription, !text.isEmpty else { return }
            KeySender.type(text)
        }
    }

    /// Stop listening and throw the transcription away — for when the bar
    /// changes out from under a dictation (e.g. a permission prompt) and
    /// typing into whatever is focused would be worse than losing it.
    func cancel() {
        startRequested = false
        guard isListening else { return }
        tearDown()
        latestTranscription = ""
    }

    private func tearDown() {
        startRequested = false
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        isListening = false
        onStateChange?(false)
    }
}
