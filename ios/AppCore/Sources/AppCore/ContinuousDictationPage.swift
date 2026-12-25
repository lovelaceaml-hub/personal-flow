#if os(iOS)
import PersonalFlowContracts
import SwiftUI

/// Shown while the app records a dictation for the keyboards, after the keyboard could not or because the
/// Dictate control started it. iOS has no way for an app to go back by itself, so this says how.
struct ContinuousDictationPage: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let host: SessionHost

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)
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
            Spacer(minLength: 0)
            // Beside each other, very large words would break into three lines.
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Button { host.cancelQuickNote() } label: { Text("Cancel").frame(maxWidth: .infinity, minHeight: 30) }
                    .buttonStyle(.bordered)
                Button { host.finishQuickNote() } label: {
                    Text("Stop and save").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 30)
                }
                .flowProminent()
            }
        }
        .padding(24)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}
#endif
