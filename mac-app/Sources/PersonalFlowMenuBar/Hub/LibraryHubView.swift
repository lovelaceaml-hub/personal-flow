import PersonalFlowContracts
import SwiftUI

/// Words, snippets and writing rules. The sidebar chooses the part.
struct LibraryHubView: View {
    @Bindable var model: HubModel

    var body: some View {
        switch model.libraryPage {
        case .words: WordsPage(model: model)
        case .snippets: SnippetsPage(model: model)
        case .writing: WritingHubView(model: model)
        }
    }
}

struct LibraryHeader<Action: View>: View {
    let title: String
    var count: Int?
    @ViewBuilder let action: Action

    var body: some View {
        HStack {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let count {
                Text(count.formatted()).font(.title3).foregroundStyle(.secondary).accessibilityLabel("\(count) saved")
            }
            Spacer()
            action
        }
        .padding([.top, .horizontal], 20)
    }
}

private struct WordsPage: View {
    @Bindable var model: HubModel
    @State private var showImport = false
    @State private var importError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LibraryHeader(title: "Words", count: model.shownWords.count) {
                Button("Import…") { showImport = true }
            }
            HStack {
                TextField("Word or phrase", text: $model.newWord.correct).textFieldStyle(.roundedBorder)
                TextField("Heard as (optional)", text: $model.newWord.heard).textFieldStyle(.roundedBorder)
                Button("Add") {
                    if model.addVocabulary(wrong: model.newWord.heard, correct: model.newWord.correct) {
                        model.newWord.heard = ""
                        model.newWord.correct = ""
                    }
                }
                .flowProminent()
                .disabled(model.newWord.correct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)

            List(model.shownWords) { entry in
                HStack {
                    Text(entry.correct).fontWeight(.semibold)
                    if !entry.wrong.isEmpty {
                        Text("Heard as “\(entry.wrong)”").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) { model.records.remove(entry) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(entry.correct)")
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .overlay {
                if model.shownWords.isEmpty {
                    ContentUnavailableView("No words yet", systemImage: "character.book.closed",
                                           description: Text("Add names and terms that dictation should spell your way."))
                }
            }
        }
        // Teach word on a record adds a word while this page is away.
        .onAppear { model.reloadLibrary() }
        .sheet(isPresented: $showImport) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Import words").font(.headline)
                Text("Paste one word per line, or `heard as,correct`.").font(.caption).foregroundStyle(.secondary)
                if let importError { Text(importError).foregroundStyle(FlowTheme.failure) }
                TextEditor(text: $model.newWord.pasted).frame(height: 180).border(Color.secondary.opacity(0.3))
                HStack {
                    Spacer()
                    Button("Cancel") { showImport = false }.keyboardShortcut(.cancelAction)
                    Button("Import") {
                        let count: Int
                        do { count = try model.importVocabularyCSV(model.newWord.pasted) } catch {
                            importError = error.localizedDescription
                            return
                        }
                        guard count > 0 else {
                            importError = "Paste at least one word to import."
                            return
                        }
                        importError = nil
                        model.toast = "Imported \(count) word\(count == 1 ? "" : "s")."
                        model.newWord.pasted = ""
                        showImport = false
                    }
                    .flowProminent()
                }
            }
            .padding(20)
            .frame(width: 440)
        }
    }
}

private struct SnippetsPage: View {
    @Bindable var model: HubModel
    @State private var snippet: SnippetDraft?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LibraryHeader(title: "Snippets", count: model.shownSnippets.count) {
                Button("Add Snippet") { snippet = SnippetDraft(SnippetEntry(trigger: "", expansion: ""), isNew: true) }
            }
            PersonalLibraryView(
                database: model.coordinator.database,
                entries: model.shownSnippets,
                save: model.saveSnippet,
                willImport: model.records.finishSnippetDelete,
                delete: model.records.delete,
                reload: {
                    model.reloadLibrary()
                    model.coordinator.triggerBackgroundSync()
                },
                edit: { snippet = model.records.snippetDrafts[$0.id] ?? SnippetDraft($0) }
            )
            .scrollContentBackground(.hidden)
        }
        .sheet(isPresented: Binding(get: { snippet != nil }, set: { if !$0 { snippet = nil } })) {
            if let shown = snippet {
                SnippetEditorView(draft: Binding(get: { snippet ?? shown }, set: { if snippet != nil { snippet = $0 } }),
                                  existing: model.shownSnippets, save: model.saveSnippet, delete: { entry in
                                      // The edit waits with the delete, so Undo brings it back too.
                                      model.records.snippetDrafts[shown.original.id] = snippet?.isChanged == true ? snippet : nil
                                      model.records.delete(entry)
                                      snippet = nil
                                  },
                                  close: {
                                      model.records.snippetDrafts[shown.original.id] = nil
                                      snippet = nil
                                  })
                    .formStyle(.grouped)
                    .frame(width: 460, height: 520)
            }
        }
    }
}
