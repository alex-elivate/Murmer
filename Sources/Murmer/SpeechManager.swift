import Foundation
import Speech
import AVFoundation

final class SpeechManager: NSObject, @unchecked Sendable {
    static let shared = SpeechManager()

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()

    private var currentText = ""
    private var tapInstalled = false
    private var stopCompletion: ((String) -> Void)?
    // Invalidates callbacks from a previous recognition session.
    private var generation = 0

    var onPartialResult: ((String) -> Void)?
    /// Reports the input level (0...1) while recording. Called on the main thread.
    var onAudioLevel: ((Float) -> Void)?

    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { authStatus in
            print("Speech recognition authorization: \(authStatus.rawValue) (\(authStatus == .authorized ? "authorized" : "NOT authorized"))")
        }
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            print("Microphone access: \(granted ? "granted" : "DENIED")")
        }
    }

    /// Returns nil when recording can proceed, otherwise a user-facing reason it can't.
    func preflightError() -> String? {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            break
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { _ in }
            return "Approve the Speech Recognition prompt, then try again"
        default:
            return "Speech Recognition is off: System Settings → Privacy & Security → Speech Recognition"
        }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            return "Approve the Microphone prompt, then try again"
        default:
            return "Microphone is off: System Settings → Privacy & Security → Microphone"
        }

        guard let recognizer = speechRecognizer else {
            return "Speech recognizer could not be created for en-US"
        }
        if !recognizer.isAvailable {
            return "Speech recognizer unavailable (enable Dictation in System Settings → Keyboard, or check network)"
        }
        return nil
    }

    /// Must be called on the main thread. `onError` is called on the main thread.
    func startRecording(onError: @escaping @Sendable (String) -> Void) {
        stopEngine()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        currentText = ""
        stopCompletion = nil
        generation += 1

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onError("No usable microphone input — check Microphone permission")
            return
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.recognitionRequest?.append(buffer)
            let level = Self.rmsLevel(buffer)
            DispatchQueue.main.async { self.onAudioLevel?(level) }
        }
        tapInstalled = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            stopEngine()
            print("Audio engine failed to start: \(error)")
            onError("Audio engine failed to start: \(error.localizedDescription)")
            return
        }

        let gen = generation
        recognitionTask = speechRecognizer?.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            // Pull the Sendable pieces out before hopping queues; the result
            // object itself is not Sendable under Swift 6.
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let nsError = error as NSError?

            DispatchQueue.main.async {
                guard gen == self.generation else { return }

                if let text {
                    self.currentText = text
                    self.onPartialResult?(text)
                }

                if isFinal || nsError != nil {
                    if let nsError {
                        print("Recognition ended with error: \(nsError.domain) \(nsError.code): \(nsError.localizedDescription)")
                    }
                    self.stopEngine()
                    self.recognitionRequest = nil
                    self.recognitionTask = nil
                    self.finishStop()
                }
            }
        }
    }

    /// Must be called on the main thread. `completion` is called once, on the main thread,
    /// with the final transcription (possibly empty).
    func stopRecording(completion: @escaping @Sendable (String) -> Void) {
        stopCompletion = completion

        guard recognitionTask != nil else {
            // Recognition already ended (error or final result) — report what we have.
            finishStop()
            return
        }

        stopEngine()
        recognitionRequest?.endAudio()

        // Fallback in case the recognizer never delivers a final result.
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self, gen == self.generation else { return }
            self.finishStop()
        }
    }

    /// Abandons an in-flight recording without delivering a result.
    func cancelRecording() {
        generation += 1
        stopEngine()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        currentText = ""
        stopCompletion = nil
    }

    private func finishStop() {
        guard let completion = stopCompletion else { return }
        stopCompletion = nil
        completion(currentText)
    }

    private func stopEngine() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    private static func rmsLevel(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let frameCount = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<frameCount {
            sum += data[i] * data[i]
        }
        let rms = sqrt(sum / Float(frameCount))
        // Map roughly -50dB...0dB onto 0...1.
        let db = 20 * log10(max(rms, 0.00001))
        return max(0, min(1, (db + 50) / 50))
    }
}
