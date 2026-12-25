#if os(iOS)
import PersonalFlowContracts
import SwiftUI

/// Shown while the app records a dictation for the keyboards, after the keyboard could not or because the
/// Dictate control started it. iOS has no way for an app to go back by itself, so this says how.
struct ContinuousDictationPage: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let host: SessionHost

    var body: some View {
        GeometryReader { space in
            // On an open Duo the words and the buttons have a side each, so nothing lies across the hinge.
            switch PaneArrangement(in: space) {
            case .beside(let leading, let gap) where gap > 0:
                HStack(spacing: gap) {
                    words.frame(width: leading)
                    buttons(VStackLayout(spacing: 12)).frame(maxWidth: .infinity)
                }
                .frame(maxHeight: .infinity)
            case .stacked(let top, let gap):
                VStack(spacing: gap) {
                    words.frame(height: top)
                    buttons(sideBySide).frame(maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity)
            default:
                VStack(spacing: 0) {
                    words.frame(maxHeight: .infinity)
                    buttons(sideBySide)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color(.systemGroupedBackground))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    /// Very large words can need more than their side has. Then they scroll.
    private var words: some View {
        ViewThatFits(in: .vertical) {
            wordsAlone
            ScrollView { wordsAlone }
        }
    }

    private var wordsAlone: some View {
        VStack(spacing: 24) {
            Image(systemName: "waveform")
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("Listening")
                    Text(RecordingBarState.timer(host.recordedSeconds)).monospacedDigit()
                }
                .font(.title2.weight(.semibold))
                Text("Go back to your app and keep talking. Tap the check mark in the keyboard to finish.")
                    .font(.body)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(maxWidth: 480)
    }

    /// Beside each other, very large words would break into three lines.
    private var sideBySide: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
    }

    private func buttons(_ layout: some Layout) -> some View {
        layout {
            Button { host.cancelQuickNote() } label: { Text("Cancel").frame(maxWidth: .infinity, minHeight: 30) }
                .buttonStyle(.bordered)
            Button { host.finishQuickNote() } label: {
                Text("Stop and save").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 30)
            }
            .flowProminent()
        }
        .padding(24)
        .frame(maxWidth: 480)
    }
}
#endif
