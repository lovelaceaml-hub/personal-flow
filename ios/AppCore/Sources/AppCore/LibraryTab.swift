#if os(iOS)
import PersonalFlowContracts
import SwiftUI

/// What Personal Flow knows about the person's words and how it writes them.
struct LibraryTab: View {
    enum Part: String, CaseIterable, Identifiable {
        case words = "Words", snippets = "Snippets", writing = "Writing"
        var id: Self { self }
    }

    enum Page: Equatable {
        case newWord
        case word(VocabEntry)
        case snippet(SnippetEntry)
    }

    let host: SessionHost
    @State private var part: Part = .words
    @State private var search = ""
    @State private var page: Page?
    @State private var newWord = WordDraft()
    /// Snippets being edited. They wait here when the person goes back without saving.
    @State private var drafts: [String: SnippetEntry] = [:]
    @State private var newSnippet = SnippetEntry(trigger: "", expansion: "")
    @State private var writing: WritingProfile?
    @State private var problem: String?

    var body: some View {
        Panes(host: host, showsMain: Binding(get: { page != nil }, set: { if !$0 { page = nil } })) { arrangement in
            Group {
                switch part {
                case .words: words(arrangement)
                case .snippets:
                    PersonalLibraryView(
                        database: host.database, entries: host.snippets, selected: arrangement == .single ? nil : openSnippetID,
                        save: host.saveSnippet, delete: delete, reload: host.reloadAll, edit: { page = .snippet($0) }
                    )
                case .writing:
                    List {
                        WritingSections(profile: $writing, database: host.database, problem: $problem)
                        if arrangement == .single { tones }
                    }
                }
            }
            .paneList()
            .safeAreaBar(edge: .top) {
                ListHeader(search: part == .words && !host.vocabulary.isEmpty ? $search : nil, prompt: "Find a word") {
                    Picker("Show", selection: $part) {
                        ForEach(Part.allCases) { Text($0.rawValue).tag($0) }
                    }
                }
            }
            .navigationTitle("Library")
            .toolbar {
                if part != .writing {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(part == .words ? "Add Word" : "Add Snippet", systemImage: "plus") {
                            page = part == .words ? .newWord : .snippet(newSnippet)
                        }
                    }
                }
            }
            .refreshable {
                host.reloadVocabulary()
                await host.syncNow()
            }
        } main: { arrangement in
            if part == .writing, arrangement != .single {
                List { tones }.paneList()
            } else {
                Lingering(value: page, isOn: arrangement == .single) { detail($0) }.paneList()
            }
        }
        .problemAlert($problem)
        .onAppear(perform: host.reloadVocabulary)
        .onChange(of: part) { page = nil }
    }

    // MARK: Words

    private var matching: [VocabEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return host.vocabulary }
        return host.vocabulary.filter {
            $0.correct.localizedStandardContains(query) || $0.wrong.localizedStandardContains(query)
        }
    }

    private func words(_ arrangement: PaneArrangement) -> some View {
        List {
            Section {
                if matching.isEmpty {
                    Text(host.vocabulary.isEmpty ? "Add a name or word that dictation gets wrong." : "No matching words.")
                        .foregroundStyle(.secondary)
                }
                ForEach(matching) { entry in
                    Button { page = .word(entry) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.correct)
                            if entry.hasCorrection {
                                Text("Heard as \(entry.wrong)").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain)
                    .selectedRow(arrangement != .single && page == .word(entry))
                    .swipeActions { Button("Remove", role: .destructive) { remove(entry) }.tint(FlowTheme.deleteSwipe) }
                }
            }
        }
    }

    private func remove(_ entry: VocabEntry) {
        do {
            try host.removeLibraryEntry(entry)
            if page == .word(entry) { page = nil }
        } catch { problem = "The word could not be removed. Try again." }
    }

    // MARK: Snippets

    private var openSnippetID: String? {
        if case .snippet(let entry) = page { entry.id } else { nil }
    }

    private func draft(_ entry: SnippetEntry) -> Binding<SnippetEntry> {
        Binding(
            get: { entry.id == newSnippet.id ? newSnippet : drafts[entry.id] ?? entry },
            set: { if entry.id == newSnippet.id { newSnippet = $0 } else { drafts[entry.id] = $0 } }
        )
    }

    private func closeSnippet(_ entry: SnippetEntry) {
        page = nil
        drafts[entry.id] = nil
        if entry.id == newSnippet.id { newSnippet = SnippetEntry(trigger: "", expansion: "") }
    }

    private func delete(_ entry: SnippetEntry) {
        host.deleteSnippet(entry)
        if openSnippetID == entry.id { closeSnippet(entry) }
    }

    // MARK: Writing

    private var tones: some View {
        Section {
            ForEach(host.tones) { tone in
                VStack(alignment: .leading, spacing: 2) {
                    Text(tone.name)
                    Text(tone.instructions).font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Tones")
        } footer: {
            Text("Choose a tone on the keyboard.")
        }
    }

    // MARK: Pages

    @ViewBuilder private func detail(_ page: Page?) -> some View {
        switch page {
        case .newWord:
            NewWordPage(draft: $newWord, problem: $problem) { word, correction in
                try host.saveLibraryWord(word, replacing: correction)
                newWord = WordDraft()
                search = ""
                self.page = nil
            }
            .navigationTitle("New Word")
        case .word(let entry):
            WordPage(entry: entry) { remove(entry) }.navigationTitle("Word")
        case .snippet(let entry):
            SnippetEditorView(entry: draft(entry), existing: host.snippets, save: host.saveSnippet,
                              delete: host.deleteSnippet, close: { closeSnippet(entry) })
                .id(entry.id)
                .navigationTitle(entry.id == newSnippet.id ? "New Snippet" : "Snippet")
        case nil:
            ContentUnavailableView(part == .words ? "Choose a word" : "Choose a snippet", systemImage: "character.book.closed")
        }
    }
}

private extension VocabEntry {
    var hasCorrection: Bool { !wrong.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

private struct WordDraft: Equatable {
    var word = ""
    var heard = ""
}

private struct NewWordPage: View {
    @Binding var draft: WordDraft
    @Binding var problem: String?
    let save: (String, String) throws -> Void

    var body: some View {
        Form {
            Section {
                TextField("Word or name", text: $draft.word)
                TextField("Often heard as (optional)", text: $draft.heard)
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            Button("Save") {
                do { try save(draft.word, draft.heard) } catch {
                    problem = "The word could not be saved. Check available storage and try again."
                }
            }
            .disabled(draft.word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

private struct WordPage: View {
    let entry: VocabEntry
    let remove: () -> Void
    @State private var confirming = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Spelling", value: entry.correct)
                if entry.hasCorrection { LabeledContent("Heard as", value: entry.wrong) }
            }
            Button("Remove Word", role: .destructive) { confirming = true }
                .confirmationDialog("Remove “\(entry.correct)”?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Remove Word", role: .destructive, action: remove)
                }
        }
    }
}

/// How dictation is cleaned up. Changes save themselves.
private struct WritingSections: View {
    @Binding var profile: WritingProfile?
    let database: FlowDatabase
    @Binding var problem: String?

    private var current: WritingProfile { profile ?? database.resolveWritingProfile(forBundleID: nil) }

    var body: some View {
        Section {
            Picker("Cleanup", selection: value(\.strength)) {
                ForEach(CleanupStrength.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
        } footer: {
            Text("Verbatim keeps your words. Light fixes punctuation and grammar. Concise also removes filler.")
        }
        Section {
            Toggle("Smart formatting and lists", isOn: value(\.smartFormatting)).disabled(current.strength == .verbatim)
            Toggle("Structure spoken prompts", isOn: value(\.structurePrompts))
        } footer: {
            Text("Say “new paragraph,” “bullet point” or “checklist item” while you dictate.")
        }
    }

    private func value<T>(_ key: WritableKeyPath<WritingProfile, T>) -> Binding<T> {
        Binding(get: { current[keyPath: key] }, set: { new in
            var next = current
            next[keyPath: key] = new
            do {
                try database.setWritingProfile(next)
                profile = next
            } catch { problem = "Your writing settings could not be saved." }
        })
    }
}
#endif
