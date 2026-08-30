import ApplicationServices
import AppKit

class InputSimulator {

    static var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    static func requestAccessibilityPermission() -> Bool {
        // Literal value of kAXTrustedCheckOptionPrompt, which Swift 6 strict
        // concurrency won't let us reference directly.
        let options: NSDictionary = ["AXTrustedCheckOptionPrompt": true]
        let accessEnabled = AXIsProcessTrustedWithOptions(options)
        if !accessEnabled {
            print("Accessibility access not granted. Enable Murmer in System Settings → Privacy & Security → Accessibility.")
        }
        return accessEnabled
    }

    static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    static func typeString(_ text: String) {
        // Pasting is faster and more reliable than simulating individual key
        // presses, especially for punctuation and non-ASCII characters.
        let pasteboard = NSPasteboard.general
        let previousContents = pasteboard.string(forType: .string)

        copyToClipboard(text + " ")
        simulatePaste()

        // Restore whatever the user had on the clipboard once the paste has landed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if let previousContents {
                copyToClipboard(previousContents)
            }
        }
    }

    private static func simulatePaste() {
        guard hasAccessibilityPermission else {
            print("Cannot paste: Accessibility permission not granted.")
            return
        }

        let source = CGEventSource(stateID: .hidSystemState)

        // 'v' keycode is 9
        let vKeyCode: CGKeyCode = 9

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            print("Cannot paste: failed to create CGEvents.")
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        usleep(20_000)
        keyUp.post(tap: .cghidEventTap)
    }
}
