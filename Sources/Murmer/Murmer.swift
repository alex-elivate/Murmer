import SwiftUI
import KeyboardShortcuts
import Speech
import AVFoundation
import ApplicationServices

@main
struct MurmerApp: App {
    @StateObject private var appState = AppState.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        MenuBarExtra("Murmer", systemImage: appState.isRecording ? "mic.fill" : "mic") {
            Button(appState.isRecording ? "Stop Recording" : "Start Recording") {
                AppState.shared.toggleRecording()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])

            Divider()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: [.command])
        }
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    var hudPanel: NSPanel!

    func applicationDidFinishLaunching(_ notification: Notification) {
        SpeechManager.shared.requestPermissions()
        InputSimulator.requestAccessibilityPermission()
        DictationCleanup.prewarm()

        setupHUD()

        SpeechManager.shared.onPartialResult = { text in
            DispatchQueue.main.async { AppState.shared.transcribedText = text }
        }
        SpeechManager.shared.onAudioLevel = { level in
            DispatchQueue.main.async { AppState.shared.audioLevel = level }
        }

        // Push-to-talk: hold the hotkey to record, release to transcribe and type.
        KeyboardShortcuts.onKeyDown(for: .toggleRecording) {
            AppState.shared.pushToTalkPressed()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleRecording) {
            AppState.shared.pushToTalkReleased()
        }

        AppState.shared.onHUDVisibilityChange = { [weak self] visible in
            if visible {
                self?.hudPanel.orderFrontRegardless()
            } else {
                self?.hudPanel.orderOut(nil)
            }
        }

        if CommandLine.arguments.contains("--selftest") {
            runSelfTest()
        }
    }

    func setupHUD() {
        let hudView = HUDView(appState: AppState.shared)

        // A non-activating panel so showing the HUD never steals focus from the
        // app the user is dictating into.
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 130),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )

        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: hudView)

        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - 240, y: frame.minY + 80))
        }

        hudPanel = panel
    }

    // MARK: - Self-test (--selftest)

    private func runSelfTest() {
        setvbuf(stdout, nil, _IONBF, 0)
        print("=== Murmer self-test ===")
        print("Bundle: \(Bundle.main.bundleIdentifier ?? "nil") at \(Bundle.main.bundlePath)")
        selfTestWaitForPermissions(deadline: Date().addingTimeInterval(60))
    }

    private func selfTestWaitForPermissions(deadline: Date) {
        let speech = SFSpeechRecognizer.authorizationStatus()
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)

        if speech == .notDetermined || mic == .notDetermined {
            guard Date() < deadline else {
                print("Timed out waiting for permission prompts to be answered.")
                NSApp.terminate(nil)
                return
            }
            print("Waiting for permission prompts to be answered…")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.selfTestWaitForPermissions(deadline: deadline)
            }
            return
        }

        selfTestLogPermissions()

        guard speech == .authorized, mic == .authorized else {
            print("RESULT: permissions missing — recording cannot work. See statuses above.")
            NSApp.terminate(nil)
            return
        }

        print("Cleanup demo: '\(TextCleaner.clean("Um, so I I think, uh, this is, hmm, working now."))'")
        print("Recording for 6 seconds — SPEAK NOW…")

        SpeechManager.shared.onPartialResult = { text in
            print("  partial: \(text)")
        }
        SpeechManager.shared.startRecording { message in
            print("  START ERROR: \(message)")
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) {
            SpeechManager.shared.stopRecording { finalText in
                Task { @MainActor in
                    print("FINAL RAW: '\(finalText)'")
                    print("REGEX CLEANED: '\(TextCleaner.clean(finalText))'")

                    let sample = "Um, so the meeting is at 3pm no wait 4pm, and uh, tell tell John."
                    print("LLM demo input:  '\(sample)'")
                    let demoStart = Date()
                    if let llmDemo = await DictationCleanup.llmClean(sample) {
                        print("LLM demo output: '\(llmDemo)' (\(String(format: "%.2f", Date().timeIntervalSince(demoStart)))s)")
                    } else {
                        print("LLM demo output: unavailable after \(String(format: "%.2f", Date().timeIntervalSince(demoStart)))s — regex fallback would be used")
                    }

                    if !finalText.isEmpty, let llmReal = await DictationCleanup.llmClean(finalText) {
                        print("LLM CLEANED: '\(llmReal)'")
                    }

                    print("Accessibility (needed to auto-type): \(AXIsProcessTrusted())")
                    print("=== self-test complete ===")
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private func selfTestLogPermissions() {
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        print("Speech auth=\(label(for: SFSpeechRecognizer.authorizationStatus()))"
            + " | Mic auth=\(label(for: AVCaptureDevice.authorizationStatus(for: .audio)))"
            + " | Accessibility=\(AXIsProcessTrusted())")
        print("Recognizer exists=\(recognizer != nil)"
            + " available=\(recognizer?.isAvailable ?? false)"
            + " onDevice=\(recognizer?.supportsOnDeviceRecognition ?? false)")
    }

    private func label(for status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .denied: return "DENIED"
        case .restricted: return "RESTRICTED"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }

    private func label(for status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .denied: return "DENIED"
        case .restricted: return "RESTRICTED"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }
}
