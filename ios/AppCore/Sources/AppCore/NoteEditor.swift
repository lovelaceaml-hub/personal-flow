#if os(iOS)
import PersonalFlowContracts
import SwiftUI

struct NoteEditor: View {
    @Environment(\.dismiss) private var dismiss
    let host: SessionHost
    let note: QuickNote
    @State private var draft: NoteDraft
    @State private var confirmDelete = false
    @State private var problem: String?

    init(host: SessionHost, note: QuickNote) {
        self.host = host
        self.note = note
        _draft = State(initialValue: NoteDraft(title: note.title, body: note.body))
    }

    var body: some View {
        Form {
            Section {
                TextField("Title", text: $draft.title)
                TextEditor(text: $draft.body).frame(minHeight: 200)
                    .accessibilityLabel("Note text")
            }
            Section {
                Button("Delete Note", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle("Edit Note")
        .navigationBarTitleDisplayMode(.inline)
        .editorCancel(unsaved: draft.isChanged(from: note))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save(draft.applied(to: note)) }
                    .disabled(!draft.canSave || !draft.isChanged(from: note))
            }
        }
        .confirmationDialog("Delete this note?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Note", role: .destructive) {
                var deleted = note
                deleted.updatedAt = Date()
                deleted.deletedAt = deleted.updatedAt
                save(deleted)
            }
        }
        .problemAlert($problem)
    }

    private func save(_ next: QuickNote) {
        problem = host.replaceNote(next, ifUnchanged: note)
        if problem == nil { dismiss() }
    }
}

extension View {
    /// Cancel for an editor page, in place of Back. It asks before dropping changes. The tab bar is hidden
    /// because tapping the current tab would leave the page without asking.
    func editorCancel(unsaved: Bool) -> some View {
        modifier(EditorCancel(unsaved: unsaved))
    }
}

private struct EditorCancel: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false
    let unsaved: Bool

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden()
            .toolbarVisibility(.hidden, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if unsaved { confirmDiscard = true } else { dismiss() }
                    }
                }
            }
            .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
    }
}
#endif
