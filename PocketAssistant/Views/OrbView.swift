import SwiftUI

/// The round status light: Off / Loading / Listening / Thinking / Speaking / Recording (with timer).
struct OrbView: View {
    let state: OrbState
    let recordingStartedAt: Date?

    @State private var pulse = false

    private var colors: [Color] {
        switch state {
        case .off: return [Color.gray.opacity(0.35), Color.gray.opacity(0.15)]
        case .loading: return [Color.orange.opacity(0.8), Color.yellow.opacity(0.4)]
        case .listening: return [Color.teal, Color.blue.opacity(0.5)]
        case .thinking: return [Color.indigo, Color.purple.opacity(0.5)]
        case .speaking: return [Color.green, Color.teal.opacity(0.5)]
        case .recording: return [Color.red, Color.pink.opacity(0.5)]
        case .paused: return [Color.gray.opacity(0.6), Color.orange.opacity(0.3)]
        }
    }

    private var icon: String {
        switch state {
        case .off: return "power"
        case .loading: return "arrow.down.circle"
        case .listening: return "ear"
        case .thinking: return "sparkles"
        case .speaking: return "speaker.wave.2.fill"
        case .recording: return "record.circle"
        case .paused: return "pause.fill"
        }
    }

    private var animates: Bool {
        state != .off && state != .paused
    }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: colors, center: .center, startRadius: 5, endRadius: 90))
                    .frame(width: 150, height: 150)
                    .scaleEffect(animates && pulse ? 1.06 : 0.96)
                    .shadow(color: colors[0].opacity(0.45), radius: animates ? 20 : 4)
                Image(systemName: icon)
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .animation(animates ? .easeInOut(duration: 1.1).repeatForever(autoreverses: true) : .default, value: pulse)
            .onAppear { pulse = true }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Assistant status: \(state.title)")

            if state == .recording, let start = recordingStartedAt {
                TimelineView(.periodic(from: start, by: 1)) { context in
                    Text("Recording · \(SpeechText.duration(context.date.timeIntervalSince(start)))")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.red)
                }
            } else {
                Text(state.title)
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
