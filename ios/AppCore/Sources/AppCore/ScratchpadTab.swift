#if os(iOS)
import PersonalFlowContracts
import SwiftUI

/// Notes, typed or spoken.
struct ScratchpadTab: View {
    let host: SessionHost
    let records: RecordsModel

    var body: some View {
        RecordsPlace(host: host, records: records, kind: .notes, title: "Scratchpad", add: ("New note", records.newNote)) { _ in
        } bottom: {
            QuickNoteButton(host: host)
        } empty: {
            ContentUnavailableView("No notes yet", systemImage: "note.text", description: Text("Tap the microphone to speak one, or + to write one."))
        }
    }
}
#endif
