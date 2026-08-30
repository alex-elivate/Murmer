import SwiftUI

struct HUDView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        VStack {
            switch appState.phase {
            case .hidden:
                EmptyView()
            case .listening:
                pill {
                    PulsingDot()
                    LevelMeter(level: appState.audioLevel)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Listening")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                        Text(appState.transcribedText.isEmpty ? "Speak now…" : appState.transcribedText)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .truncationMode(.head)
                    }
                }
            case .transcribing:
                pill {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text("Transcribing…")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                }
            case .polishing:
                pill {
                    Image(systemName: "wand.and.stars")
                        .foregroundStyle(.white.opacity(0.8))
                    Text("Cleaning up…")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                }
            case .typed(let text):
                pill {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(text)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .truncationMode(.head)
                }
            case .notice(let message):
                pill {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .lineLimit(3)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.15), value: appState.phase)
    }

    private func pill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) {
            content()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.78))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
        )
        .frame(maxWidth: 440)
    }
}

private struct PulsingDot: View {
    @State private var pulsing = false

    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: 12, height: 12)
            .scaleEffect(pulsing ? 1.0 : 0.7)
            .opacity(pulsing ? 1.0 : 0.6)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
    }
}

private struct LevelMeter: View {
    var level: Float
    private static let multipliers: [CGFloat] = [0.5, 0.9, 1.2, 0.8, 0.6]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { index in
                Capsule()
                    .fill(Color.red)
                    .frame(width: 3, height: 5 + CGFloat(level) * 26 * Self.multipliers[index])
            }
        }
        .frame(height: 36)
        .animation(.easeOut(duration: 0.08), value: level)
    }
}
