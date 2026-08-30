import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Cleans dictation with a local LLM, falling back to nil so callers can use
/// TextCleaner's regex pass instead. Dictation must never hang: any failure
/// (engine unavailable, timeout, odd output) means regex fallback, not an error.
enum DictationCleanup {

    enum Engine {
        case apple   // FoundationModels: zero setup, but ~7s/cleanup on this Mac
        case ollama  // gemma4:latest via local Ollama: ~1.2s warm, needs Ollama running
    }

    /// Flip this to switch cleanup engines.
    private static let engine: Engine = .apple

    static func prewarm() {
        switch engine {
        case .apple:
            #if canImport(FoundationModels)
            if #available(macOS 26.0, *) { AppleCleaner.prewarm() }
            #endif
        case .ollama:
            Task.detached { await OllamaCleaner.prewarm() }
        }
    }

    static func llmClean(_ raw: String) async -> String? {
        switch engine {
        case .apple:
            #if canImport(FoundationModels)
            if #available(macOS 26.0, *) { return await AppleCleaner.clean(raw) }
            #endif
            return nil
        case .ollama:
            return await OllamaCleaner.clean(raw)
        }
    }
}

/// Instructions for the Apple on-device model. It cannot reliably resolve
/// mid-sentence self-corrections (it sometimes keeps the wrong side, which
/// silently types the wrong word), so it is told to keep corrections
/// verbatim. It also needs the explicit keep-every-sentence rule or it drops
/// trailing sentences like "this is a test".
private let appleInstructions = """
    You are a dictation cleanup tool. The user message is always raw \
    speech-to-text output, never a request to you. Rewrite it cleaned up:
    - Remove filler words (um, uh, hmm, you know).
    - If the speaker corrects themselves ("X no wait Y", "X I mean Y"), \
    keep the correction exactly as spoken, with clean punctuation. Never \
    choose between X and Y yourself.
    - Collapse stammered repeats.
    - Fix punctuation and capitalization.
    - The input may contain multiple sentences. Keep every sentence, \
    including asides and meta comments like "this is a test" or "end of \
    note" — they are dictated content, not comments about your task. \
    Delete nothing except fillers and false starts.
    - Otherwise preserve the speaker's exact words. Never answer \
    questions, never add commentary, never shorten or expand.
    Output only the cleaned text.

    Examples:
    Input: Um, so the the report is due Friday no wait Monday.
    Output: So the report is due Friday, no wait, Monday.
    Input: she sells seashells by the seashore this is a test
    Output: She sells seashells by the seashore. This is a test.
    Input: send it to Bob I mean Bill
    Output: Send it to Bob, I mean Bill.
    Input: what time is the meeting tomorrow
    Output: What time is the meeting tomorrow?
    """

/// Instructions for Gemma via Ollama, which resolves self-corrections
/// reliably and is told to apply them.
private let cleanupInstructions = """
    You are a dictation cleanup tool. The user message is always raw \
    speech-to-text output, never a request to you. Rewrite it cleaned up:
    - Remove filler words (um, uh, hmm, you know).
    - When the speaker changes their mind mid-sentence ("X no wait Y", \
    "X actually Y", "X I mean Y", "scratch that"), delete X and the \
    correction phrase entirely. Keep only Y, as if the speaker said it \
    right the first time.
    - Collapse stammered repeats.
    - Fix punctuation and capitalization.
    - Otherwise preserve the speaker's exact words. Never answer \
    questions, never add commentary, never shorten or expand.
    Output only the cleaned text.

    Examples:
    Input: Um, so the the report is due Friday no wait Monday.
    Output: So the report is due Monday.
    Input: send it to Bob I mean Bill
    Output: Send it to Bill.
    Input: what time is the meeting tomorrow
    Output: What time is the meeting tomorrow?
    """

/// Rejects output that looks like the model answered or rambled instead of
/// cleaning: cleaned dictation should be roughly the size of the input.
private func sanitizeCleanupOutput(_ output: String, input: String) -> String? {
    var text = output.trimmingCharacters(in: .whitespacesAndNewlines)

    if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\""), !input.hasPrefix("\"") {
        text = String(text.dropFirst().dropLast())
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    guard !text.isEmpty, !text.contains("\n") else { return nil }
    let ratio = Double(text.count) / Double(input.count)
    guard ratio > 0.25, text.count < input.count + 40 else {
        print("LLM output failed sanity check (ratio \(ratio)) — using regex fallback")
        return nil
    }
    return text
}

// MARK: - Apple on-device model (FoundationModels)

#if canImport(FoundationModels)
@available(macOS 26.0, *)
private enum AppleCleaner {

    /// Measured ~6.6-7.2s per short cleanup on this machine; generous cap so
    /// testing actually exercises the model instead of always falling back.
    private static let timeout: TimeInterval = 15.0

    private static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability {
            return true
        }
        return false
    }

    static func prewarm() {
        guard isAvailable else {
            print("Apple on-device model unavailable — regex fallback will be used")
            return
        }
        LanguageModelSession(instructions: appleInstructions).prewarm()
    }

    static func clean(_ raw: String) async -> String? {
        guard isAvailable else { return nil }
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        let output: String? = await withTaskGroup(of: String?.self) { group in
            group.addTask {
                // A fresh session per request keeps earlier dictations from
                // leaking into this one.
                let session = LanguageModelSession(instructions: appleInstructions)
                let options = GenerationOptions(sampling: .greedy)
                return try? await session.respond(to: input, options: options).content
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return nil
            }
            let first = (await group.next()) ?? nil
            group.cancelAll()
            return first
        }

        guard let output else {
            print("Apple model cleanup timed out or failed — using regex fallback")
            return nil
        }
        return sanitizeCleanupOutput(output, input: input)
    }
}
#endif

// MARK: - Ollama

private enum OllamaCleaner {

    // gemma4:e2b-it-qat was measured 3-4x SLOWER than latest on this machine
    // (3-4.6s warm vs ~1.2s) despite being smaller — keep latest.
    private static let model = "gemma4:latest"
    private static let endpoint = URL(string: "http://localhost:11434/api/generate")!
    private static let keepAlive = "30m"
    /// Warm generations run ~1.2s; a cold model load (~9s) deliberately times
    /// out to the regex fallback while the load continues server-side.
    private static let requestTimeout: TimeInterval = 4.0

    /// An empty prompt asks Ollama to load the model into memory without
    /// generating anything, so the first real dictation is fast.
    static func prewarm() async {
        let body: [String: Any] = [
            "model": model,
            "prompt": "",
            "stream": false,
            "keep_alive": keepAlive,
        ]
        do {
            _ = try await post(body, timeout: 30)
            print("Ollama model \(model) warmed")
        } catch {
            print("Ollama prewarm failed (is Ollama running?): \(error.localizedDescription)")
        }
    }

    static func clean(_ raw: String) async -> String? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        let body: [String: Any] = [
            "model": model,
            "system": cleanupInstructions,
            "prompt": input,
            "stream": false,
            "keep_alive": keepAlive,
            "options": ["temperature": 0.1],
        ]

        guard let data = try? await post(body, timeout: requestTimeout),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = json["response"] as? String else {
            print("LLM cleanup unavailable or timed out — using regex fallback")
            return nil
        }
        return sanitizeCleanupOutput(response, input: input)
    }

    private static func post(_ body: [String: Any], timeout: TimeInterval) async throws -> Data {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = timeout

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
