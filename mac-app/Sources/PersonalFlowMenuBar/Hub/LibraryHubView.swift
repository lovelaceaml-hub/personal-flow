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

private struct LibraryHeader<Action: View>: View {
    let title: String
    let count: Int
    @ViewBuilder let action: Action

    var body: some View {
        HStack {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(count.formatted()).font(.title3).foregroundStyle(.secondary).accessibilityLabel("\(count) saved")
            Spacer()
            action
        }
        .padding([.top, .horizontal], 20)
    }
}

private struct WordsPage: View {
    @Bindable var model: HubModel
    @State private var newWrong = ""
    @State private var newCorrect = ""
    @State private var showImport = false
    @State private var csvText = ""
    @State private var importError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LibraryHeader(title: "Words", count: model.vocabulary.count) {
                Button("Import…") { showImport = true }
            }
            HStack {
                TextField("Word or phrase", text: $newCorrect).textFieldStyle(.roundedBorder)
                TextField("Heard as (optional)", text: $newWrong).textFieldStyle(.roundedBorder)
                Button("Add") {
                    if model.addVocabulary(wrong: newWrong, correct: newCorrect) {
                        newWrong = ""
                        newCorrect = ""
                    }
                }
                .flowProminent()
                .disabled(newCorrect.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)

            List(model.vocabulary) { entry in
                HStack {
                    Text(entry.correct).fontWeight(.semibold)
                    if !entry.wrong.isEmpty {
                        Text("Heard as “\(entry.wrong)”").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) { model.deleteVocabulary(entry) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(entry.correct)")
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .overlay {
                if model.vocabulary.isEmpty {
                    ContentUnavailableView("No words yet", systemImage: "character.book.closed",
                                           description: Text("Add names and terms that dictation should spell your way."))
                }
            }
        }
        // Teach word on a record adds a word while this page is away.
        .onAppear { model.vocabulary = model.coordinator.database.listVocabulary() }
        .sheet(isPresented: $showImport) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Import words").font(.headline)
                Text("Paste one word per line, or `heard as,correct`.").font(.caption).foregroundStyle(.secondary)
                if let importError { Text(importError).foregroundStyle(FlowTheme.failure) }
                TextEditor(text: $csvText).frame(height: 180).border(Color.secondary.opacity(0.3))
                HStack {
                    Spacer()
                    Button("Cancel") { showImport = false }.keyboardShortcut(.cancelAction)
                    Button("Import") {
                        let count: Int
                        do { count = try model.importVocabularyCSV(csvText) } catch {
                            importError = error.localizedDescription
                            return
                        }
                        guard count > 0 else {
                            importError = "Paste at least one word to import."
                            return
                        }
                        importError = nil
                        model.toast = "Imported \(count) word\(count == 1 ? "" : "s")."
                        csvText = ""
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
    @State private var snippet: SnippetEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LibraryHeader(title: "Snippets", count: model.snippets.count) {
                Button("Add Snippet") { snippet = SnippetEntry(trigger: "", expansion: "") }
            }
            PersonalLibraryView(
                database: model.coordinator.database,
                entries: model.snippets,
                save: model.saveSnippet,
                delete: model.deleteSnippet,
                reload: {
                    model.snippets = model.coordinator.database.listSnippets()
                    model.coordinator.triggerBackgroundSync()
                },
                edit: { snippet = $0 }
            )
            .scrollContentBackground(.hidden)
        }
        .sheet(isPresented: Binding(get: { snippet != nil }, set: { if !$0 { snippet = nil } })) {
            if let shown = snippet {
                SnippetEditorView(entry: Binding(get: { snippet ?? shown }, set: { if snippet != nil { snippet = $0 } }),
                                  existing: model.snippets, save: model.saveSnippet, delete: model.deleteSnippet,
                                  close: { snippet = nil })
                    .formStyle(.grouped)
                    .frame(width: 460, height: 520)
            }
        }
    }
}
