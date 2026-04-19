import AVFoundation
import Speech

/// Push-to-talk wrapper around SFSpeechRecognizer + AVAudioEngine.
final class SpeechRecognizer {
    private let recognizer = SFSpeechRecognizer()
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var finalHandler: ((String) -> Void)?
    private var lastTranscript = ""

    func start(onPartial: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized else {
                onError("Speech recognition not authorized. Grant in System Settings › Privacy & Security › Speech Recognition.")
                return
            }
            DispatchQueue.main.async { [weak self] in
                self?.reallyStart(onPartial: onPartial, onError: onError)
            }
        }
    }

    private func reallyStart(onPartial: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
        guard let recognizer, recognizer.isAvailable else {
            onError("Speech recognizer unavailable.")
            return
        }

        // Reset engine
        audioEngine.reset()
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = true
        request = req
        lastTranscript = ""

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            req.append(buffer)
        }

        do {
            try audioEngine.start()
        } catch {
            onError("Audio engine failed to start: \(error.localizedDescription)")
            return
        }

        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                self.lastTranscript = text
                onPartial(text)
            }
            if let error {
                // Ignore cancellation-style errors that fire when we explicitly stop.
                let nsErr = error as NSError
                if nsErr.domain == "kAFAssistantErrorDomain" && (nsErr.code == 1110 || nsErr.code == 216) {
                    return
                }
                onError(error.localizedDescription)
            }
        }
    }

    func stop(onFinal: @escaping (String) -> Void) {
        finalHandler = onFinal
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        request?.endAudio()
        // Give the recognizer a beat to flush the final result.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            self.task?.cancel()
            self.task = nil
            self.request = nil
            let text = self.lastTranscript
            onFinal(text)
            self.finalHandler = nil
        }
    }
}
