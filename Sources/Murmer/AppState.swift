import SwiftUI
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let toggleRecording = Self("toggleRecording", default: .init(.r, modifiers: [.command, .shift]))
}

enum HUDPhase: Equatable {
    case hidden
    case listening
    case transcribing
    case polishing
    case typed(String)
    case notice(String)
}

@MainActor
class AppState: ObservableObject {
    static let shared = AppState()

    @Published var phase: HUDPhase = .hidden
    @Published var transcribedText = ""
    @Published var audioLevel: Float = 0

    var isRecording: Bool { phase == .listening }

    var onHUDVisibilityChange: ((Bool) -> Void)?

    private var recordingStartedAt: Date?
    private var phaseGeneration = 0

    // MARK: - Entry points

    /// Hold-to-record: called when the hotkey goes down.
    func pushToTalkPressed() {
        startRecording()
    }

    /// Called when the hotkey is released: stop, clean up, and type.
    func pushToTalkReleased() {
        stopRecording()
    }

    /// Menu-bar fallback that toggles instead of push-to-talk.
    func toggleRecording() {
        if isRecording {
            stopRecording(ignoreShortPress: true)
        } else {
            startRecording()
        }
    }

    // MARK: - Recording

    func startRecording() {
        guard !isRecording else { return }

        if let error = SpeechManager.shared.preflightError() {
            showNotice(error)
            return
        }

        transcribedText = ""
        audioLevel = 0
        recordingStartedAt = Date()
        setPhase(.listening)

        SpeechManager.shared.startRecording { errorMessage in
            DispatchQueue.main.async {
                AppState.shared.recordingFailed(errorMessage)
            }
        }
    }

    func stopRecording(ignoreShortPress: Bool = false) {
        guard isRecording else { return }

        // A quick tap of the hotkey is almost never a real dictation; treat it
        // as a hint about how push-to-talk works instead of typing nothing.
        if !ignoreShortPress, let start = recordingStartedAt, Date().timeIntervalSince(start) < 0.35 {
            SpeechManager.shared.cancelRecording()
            showNotice("Hold the hotkey while you speak, release to type")
            return
        }

        setPhase(.transcribing)
        SpeechManager.shared.stopRecording { finalText in
            DispatchQueue.main.async {
                AppState.shared.handleFinalText(finalText)
            }
        }
    }

    // MARK: - Results

    private func recordingFailed(_ message: String) {
        showNotice(message)
    }

    private func handleFinalText(_ text: String) {
        let fallback = TextCleaner.clean(text)
        transcribedText = fallback

        guard !fallback.isEmpty else {
            showNotice("Didn't catch anything")
            return
        }

        setPhase(.polishing)
        let gen = phaseGeneration
        Task { @MainActor in
            let cleaned = await DictationCleanup.llmClean(text) ?? fallback
            // Drop the result if the user has already started something else.
            guard gen == self.phaseGeneration else { return }
            self.deliver(cleaned)
        }
    }

    private func deliver(_ cleaned: String) {
        transcribedText = cleaned

        guard InputSimulator.hasAccessibilityPermission else {
            // Can't synthesize Cmd+V without Accessibility, but the text is on the
            // clipboard so the user can paste manually.
            InputSimulator.copyToClipboard(cleaned + " ")
            showNotice("Copied to clipboard — grant Accessibility to auto-type")
            InputSimulator.requestAccessibilityPermission()
            return
        }

        InputSimulator.typeString(cleaned)
        setPhase(.typed(cleaned))
        autoHide(after: 1.6)
    }

    // MARK: - HUD phase management

    private func showNotice(_ message: String) {
        setPhase(.notice(message))
        autoHide(after: 3.5)
    }

    private func setPhase(_ newPhase: HUDPhase) {
        phaseGeneration += 1
        phase = newPhase
        onHUDVisibilityChange?(newPhase != .hidden)
    }

    private func autoHide(after seconds: TimeInterval) {
        let gen = phaseGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            let state = AppState.shared
            guard gen == state.phaseGeneration else { return }
            state.setPhase(.hidden)
        }
    }
}
