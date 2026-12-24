#if os(iOS)
import PersonalFlowContracts
import SwiftUI

/// For the phone test of Continuous dictation: how much sound arrived while the keyboard was away. Numbers only.
/// Shows nothing until a recording has outlived its keyboard.
struct HiddenSoundSection: View {
    let host: SessionHost
    @Environment(\.scenePhase) private var scenePhase // Read again after a visit to another app.

    var body: some View {
        let rows = scenePhase == .background ? [] : host.hiddenSound
        Group {
            if !rows.isEmpty {
                Section {
                    ForEach(rows.reversed(), id: \.at) { row in
                        LabeledContent {
                            Text("\(row.sound, specifier: "%.0f") of \(row.away, specifier: "%.0f") s").monospacedDigit()
                        } label: {
                            Text(row.at, format: .dateTime.hour().minute().second())
                            Text(row.ending.map { $0.message(saved: false) } ?? "Still recording when a keyboard came back.")
                        }
                    }
                } header: {
                    Text("Sound while the keyboard was away")
                } footer: {
                    Text("Seconds of sound that arrived, out of the seconds away.")
                }
            }
        }
    }
}
#endif
