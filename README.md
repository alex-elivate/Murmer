# Murmer

Push-to-talk dictation for macOS. Hold a hotkey, speak, and release. Murmer transcribes your speech on device, cleans it up with a local language model, and types the result into the app you are using.

Nothing you say leaves your Mac.

## How it works

1. Hold **Cmd+Shift+R** and speak. A HUD shows a live transcript and your audio level.
2. Release the key. Murmer finishes the transcription with Apple's Speech framework, running on device.
3. A local language model removes filler words (um, uh), collapses stammers, and fixes punctuation and capitalization. If the model is unavailable or slow, a built-in regex cleaner handles it instead, so dictation never hangs.
4. The cleaned text is typed into the frontmost app. Your clipboard is restored afterward.

The menu bar icon also offers a click-to-toggle mode.

## Cleanup engines

Murmer supports two local LLM engines, selected by a constant in `Sources/Murmer/LLMCleaner.swift`:

- **Apple Intelligence** (default): the on-device system model on macOS 26 and later. No setup, no extra memory cost.
- **Ollama**: any local model served at `localhost:11434`. Configured for `gemma4:latest`, which resolves mid-sentence self-corrections ("3pm no wait 4pm" becomes "4pm").

Both fall back to the regex cleaner on any failure.

## Install

Download the notarized DMG from [Releases](../../releases), open it, and drag Murmer to Applications. On first use, grant the three permissions Murmer asks for:

- **Microphone** and **Speech Recognition**: to hear and transcribe you.
- **Accessibility** (System Settings, Privacy and Security): to type the result for you. Without it, Murmer copies the text to your clipboard instead.

## Build from source

```bash
./build.sh
```

This builds with Swift Package Manager and assembles `Murmer.app`. Signing uses the identity in `MURMER_SIGN_ID` if set, and falls back to ad-hoc signing with a warning. Ad-hoc builds work, but macOS drops their permission grants on every rebuild, so a real signing identity is worth it:

```bash
MURMER_SIGN_ID="Apple Development: Your Name (TEAMID)" ./build.sh
```

`./release.sh` produces a notarized DMG and zip. It expects a Developer ID Application certificate (override the lookup with `MURMER_DEV_ID`) and notary credentials stored under a `notarytool` keychain profile.

## Troubleshooting

Run the built-in self-test to print permission state and exercise the whole pipeline:

```bash
open -W --stdout /tmp/murmer.log --stderr /tmp/murmer.log Murmer.app --args --selftest && cat /tmp/murmer.log
```

## Requirements

- macOS 14 or later. LLM cleanup with the Apple engine needs macOS 26 with Apple Intelligence enabled.
- English (US) dictation.
