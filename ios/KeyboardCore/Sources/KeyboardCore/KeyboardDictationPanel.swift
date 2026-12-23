#if os(iOS)
import SwiftUI

/// The recording and review surfaces occupy the same space as the typing keyboard.
struct KeyboardDictationPanel: View {
    enum Content {
        case recording(ready: Bool, seconds: TimeInterval, levels: [Float], caption: String, afterStop: Bool)
        case review(text: String, insertFailed: Bool)
    }

    let content: Content
    let cancel: () -> Void
    let confirm: () -> Void
    var nextKeyboard: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: cancel) {
                    Label(cancelTitle, systemImage: "xmark")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                switch content {
                case .recording(let ready, let seconds, _, _, _):
                    recordingTime(seconds, ready: ready)
                    actionButton("Done", icon: "checkmark", enabled: ready)
                case .review:
                    actionButton("Insert", icon: "arrow.down.to.line", enabled: true)
                }
            }
            .padding(.horizontal, 10)

            switch content {
            case .recording(let ready, _, let levels, let caption, let afterStop):
                VStack(spacing: 8) {
                    if ready {
                        Text("Listening")
                            .font(.headline)
                        waveform(levels)
                    } else {
                        Text("Starting microphone")
                            .font(.headline)
                        Image(systemName: "waveform")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(height: 30)
                            .accessibilityHidden(true)
                    }
                    if afterStop && caption.isEmpty {
                        Text("Words appear after you tap Done")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else {
                        recordingCaption(caption)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.horizontal, 16)
                .padding(.top, 10)
            case .review(let text, let insertFailed):
                VStack(alignment: .leading, spacing: 8) {
                    Text(insertFailed ? "Tap a text field, then Insert" : "Review dictation")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    ScrollView {
                        Text(text)
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityIdentifier("dictation-review-transcript")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 16)
                .padding(.top, 10)
            }

            if let nextKeyboard {
                HStack {
                    Button(action: nextKeyboard) {
                        Image(systemName: "globe")
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Next keyboard")
                    Spacer()
                }
                .padding(.horizontal, 6)
            }
        }
        .padding(.top, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var cancelTitle: String {
        switch content {
        case .recording: return "Cancel"
        case .review: return "Dismiss"
        }
    }

    private func actionButton(_ title: String, icon: String, enabled: Bool) -> some View {
        Button(action: confirm) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 13)
                .frame(minHeight: 44)
                .foregroundStyle(enabled ? Color.white : Color.secondary)
                .background(enabled ? Color.accentColor : Color.secondary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func recordingTime(_ seconds: TimeInterval, ready: Bool) -> some View {
        let elapsed = Int(seconds)
        return Text(String(format: "%d:%02d", elapsed / 60, elapsed % 60))
            .font(.footnote.monospacedDigit().weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(minWidth: 36)
            .opacity(ready ? 1 : 0)
            .accessibilityHidden(!ready)
            .accessibilityLabel("Recording duration")
            .accessibilityValue("\(elapsed) seconds")
    }

    private func waveform(_ levels: [Float]) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(Color.accentColor.opacity(0.36 + Double(level) * 0.64))
                    .frame(width: 5, height: 5 + CGFloat(level) * 24)
            }
        }
        .frame(height: 30)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: levels)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func recordingCaption(_ caption: String) -> some View {
        if !caption.isEmpty {
            Text(caption)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .lineLimit(4)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
#endif
