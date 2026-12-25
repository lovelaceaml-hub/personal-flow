#if os(iOS)
import PersonalFlowContracts
import SwiftUI

/// The recording and review surfaces occupy the same space as the typing keyboard.
struct KeyboardDictationPanel: View {
    enum Content {
        case recording(ready: Bool, seconds: TimeInterval, levels: [Float], caption: String, afterStop: Bool)
        case review(text: String, insertFailed: Bool, notice: String? = nil)
    }

    let content: Content
    let cancel: () -> Void
    let confirm: () -> Void
    /// The styles for the dictation in progress.
    var wand: WandMenu?
    var microphone = ""
    var nextKeyboard: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.keyboardArrangement) private var arrangement
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if arrangement == .standard { panel } else { openPanel }
        }
        // The keyboard cannot grow with the text. Past this size the controls leave no room for the words.
        .dynamicTypeSize(...largestText)
    }

    /// The review scrolls, so it has no limit.
    private var largestText: DynamicTypeSize {
        if case .recording = content { return Self.largestRecordingText }
        return .accessibility5
    }
    private static let largestRecordingText = DynamicTypeSize.accessibility1

    /// Cancel and the state are under the left hand, Done and the words under the right.
    private var openPanel: some View {
        FoldSides(.panel) {
            VStack(alignment: .leading, spacing: 10) {
                cancelButton
                switch content {
                case .recording(let ready, let seconds, let levels, _, _):
                    recordingState(ready: ready, seconds: seconds, levels: levels)
                case .review(_, let insertFailed, let notice):
                    reviewTitle(insertFailed: insertFailed, notice: notice).padding(.horizontal, 12)
                }
                Spacer(minLength: 0)
                if let nextKeyboard { globeButton(nextKeyboard) }
            }
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    confirmControls
                }
                switch content {
                case .recording(_, _, _, let caption, let afterStop):
                    recordingWords(caption, afterStop: afterStop).layoutPriority(1)
                    Spacer(minLength: 0)
                case .review(let text, _, _):
                    reviewText(text)
                }
            }
        }
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var panel: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                cancelButton
                Spacer(minLength: 0)
                confirmControls
            }
            .padding(.horizontal, 10)

            switch content {
            case .recording(let ready, let seconds, let levels, let caption, let afterStop):
                VStack(spacing: 8) {
                    recordingState(ready: ready, seconds: seconds, levels: levels)
                    recordingWords(caption, afterStop: afterStop)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.horizontal, 16)
                .padding(.bottom, nextKeyboard == nil ? 8 : 0)
            case .review(let text, let insertFailed, let notice):
                VStack(alignment: .leading, spacing: 8) {
                    reviewTitle(insertFailed: insertFailed, notice: notice)
                    reviewText(text)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 16)
                .padding(.top, 10)
            }

            if let nextKeyboard {
                HStack {
                    globeButton(nextKeyboard)
                    Spacer()
                }
                .padding(.horizontal, 6)
            }
        }
        .padding(.top, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder
    private var cancelButton: some View {
        if case .recording = content {
            KeyboardRoundButton("Cancel", icon: "xmark", action: cancel)
        } else {
            Button(action: cancel) {
                Label("Dismiss", systemImage: "xmark")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var confirmControls: some View {
        switch content {
        case .recording(let ready, _, _, _, _):
            wand?.equatable()
            KeyboardRoundButton("Done", icon: "checkmark", isMain: true, action: confirm).disabled(!ready)
        case .review:
            insertButton
        }
    }

    /// The sound, then what the microphone is doing and which one it is.
    private func recordingState(ready: Bool, seconds: TimeInterval, levels: [Float]) -> some View {
        VStack(spacing: 4) {
            if ready {
                waveform(levels)
            } else {
                Image(systemName: "waveform")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(height: 30)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 6) {
                Text(ready ? "Listening" : "Starting microphone").font(.subheadline.weight(.semibold))
                if ready { recordingTime(seconds) }
            }
            // The line is there before the name is known, so nothing moves when it arrives.
            Text(microphone.isEmpty ? " " : microphone)
                .font(.footnote).foregroundStyle(.secondary)
                .accessibilityHidden(microphone.isEmpty)
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func recordingWords(_ caption: String, afterStop: Bool) -> some View {
        if afterStop && caption.isEmpty {
            Text("Words appear when you finish")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        } else {
            recordingCaption(caption)
        }
    }

    private func reviewTitle(insertFailed: Bool, notice: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(insertFailed ? "Tap a text field, then Insert" : "Review dictation")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func reviewText(_ text: String) -> some View {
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

    private func globeButton(_ nextKeyboard: @escaping () -> Void) -> some View {
        Button(action: nextKeyboard) {
            Image(systemName: "globe")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Next keyboard")
    }

    private var insertButton: some View {
        Button(action: confirm) {
            Label("Insert", systemImage: "arrow.down.to.line")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 13)
                .frame(minHeight: 44)
                .foregroundStyle(.white)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(.plain)
    }

    private func recordingTime(_ seconds: TimeInterval) -> some View {
        let elapsed = Int(seconds)
        return Text(String(format: "%d:%02d", elapsed / 60, elapsed % 60))
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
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

    /// Four lines where the keyboard has room, two above a globe row. The room is taken before the first
    /// word arrives, so nothing around it moves while speaking.
    private func recordingCaption(_ caption: String) -> some View {
        LiveWords(caption, font: captionFont, maxLines: 4)
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            .opacity(caption.isEmpty ? 0 : 1)
            .accessibilityHidden(caption.isEmpty)
    }

    private var captionFont: UIFont {
        let size = UIContentSizeCategory(min(typeSize, Self.largestRecordingText))
        return .preferredFont(forTextStyle: .subheadline, compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
    }
}
#endif
