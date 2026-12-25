#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// What Personal Flow knows about the person's words and how it writes them: three rows, each with a list
/// behind it. On two pages the list is there at once and the rows are the choice above it.
struct MyVoiceTab: View {
    enum Part: String, CaseIterable, Identifiable {
        case words = "Dictionary", snippets = "Snippets", styles = "Styles"
        var id: Self { self }
    }

    enum Page: Equatable {
        case newWord
        case word(VocabEntry)
        /// Only which one. What it says now is read from the library.
        case snippet(String)
        case style(String)
    }

    let host: SessionHost
    @State private var part: Part = .words
    /// Its list is open. On two pages that changes nothing, because the list is always there.
    @State private var showsPart = false
    @State private var search = ""
    @State private var snippetSearch = ""
    @State private var page: Page?
    @State private var newWord = WordDraft()
    @State private var newSnippet = SnippetDraft(SnippetEntry(trigger: "", expansion: ""), isNew: true)
    @State private var newStyle = StyleDraft.new()
    @State private var problem: String?

    var body: some View {
        Panes(host: host, showsList: $showsPart,
              showsMain: Binding(get: { page != nil }, set: { if !$0 { page = nil } })) { _ in
            List(Part.allCases) { part in
                Button { open(part) } label: {
                    HStack(spacing: 8) {
                        Text(part.rawValue)
                        Spacer(minLength: 8)
                        Text(count(part).formatted()).monospacedDigit().foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
            }
            .paneList()
            .navigationTitle("My Voice")
            .navigationBarTitleDisplayMode(.inline)
            .sideMenuButton(host)
            .refreshable { await refresh() }
        } list: { arrangement in
            Group {
                switch part {
                case .words: words(arrangement)
                case .snippets:
                    PersonalLibraryView(
                        database: host.database, entries: host.shownSnippets, selected: arrangement == .single ? nil : openSnippetID,
                        search: $snippetSearch, closesSheets: host.activity == .recording, save: host.saveSnippet, willImport: host.records.finishSnippetDelete, delete: delete, reload: host.reloadAll, edit: {
                            UIApplication.endTyping()
                            show(.snippet($0.id))
                        }
                    )
                case .styles:
                    List {
                        StyleSections(model: host.records, styles: host.shownStyles, selected: arrangement == .single ? nil : openStyleID,
                                      current: .init(uses: host.stylesInUse, pick: host.useStyle), delete: delete) {
                            UIApplication.endTyping()
                            show(.style($0.id))
                        }
                    }
                }
            }
            .paneList()
            .safeAreaBar(edge: .top) {
                ListHeader(search: listSearch, prompt: part == .words ? "Find a word" : "Find a snippet") {
                    if arrangement != .single {
                        Picker("Show", selection: Binding(get: { part }, set: open)) {
                            ForEach(Part.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                }
            }
            .navigationTitle(arrangement == .single ? part.rawValue : "My Voice")
            .navigationBarTitleDisplayMode(.inline)
            // On two pages this is the first page.
            .navigationBarBackButtonHidden(arrangement != .single)
            .sideMenuButton(host, isShown: arrangement != .single)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(part.addTitle, systemImage: "plus") {
                        switch part {
                        case .words: show(.newWord)
                        case .snippets: show(.snippet(newSnippet.original.id))
                        case .styles: show(.style(newStyle.original.id))
                        }
                    }
                }
            }
            .refreshable { await refresh() }
        } main: { arrangement in
            Lingering(value: page, isOn: arrangement == .single) { detail($0) }.paneList()
        }
        .problemAlert($problem)
        .onAppear(perform: host.reloadLibrary)
        .onChange(of: part) { page = nil }
        // Folding the phone during a search stays with it.
        .onChange(of: search + snippetSearch) { _, words in if !words.isEmpty { showsPart = true } }
    }

    private func open(_ part: Part) {
        self.part = part
        showsPart = true
    }

    /// Folding the phone leaves this page over the list it came from.
    private func show(_ page: Page) {
        showsPart = true
        self.page = page
    }

    private func count(_ part: Part) -> Int {
        switch part {
        case .words: host.shownWords.count
        case .snippets: host.shownSnippets.count
        case .styles: host.shownStyles.count
        }
    }

    private func refresh() async {
        host.reloadLibrary()
        await host.syncNow()
    }

    /// The one field every list uses, because it tells the pages that the keyboard belongs to the list.
    private var listSearch: Binding<String>? {
        switch part {
        case .words: host.shownWords.isEmpty ? nil : $search
        case .snippets: host.shownSnippets.isEmpty ? nil : $snippetSearch
        case .styles: nil
        }
    }

    // MARK: Words

    private var matching: [VocabEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return host.shownWords }
        return host.shownWords.filter {
            $0.correct.localizedStandardContains(query) || $0.wrong.localizedStandardContains(query)
        }
    }

    private func words(_ arrangement: PaneArrangement) -> some View {
        List {
            Section {
                if matching.isEmpty {
                    Text(host.shownWords.isEmpty ? "Add a name or word that dictation gets wrong." : "No matching words.")
                        .foregroundStyle(.secondary)
                }
                ForEach(matching) { entry in
                    Button {
                        UIApplication.endTyping()
                        show(.word(entry))
                    } label: {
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
        host.records.remove(entry)
        if page == .word(entry) { page = nil }
    }

    // MARK: Snippets

    private var openSnippetID: String? {
        if case .snippet(let id) = page { id } else { nil }
    }

    /// An edit that waits here, or the saved snippet as it is now.
    private func draft(_ id: String) -> Binding<SnippetDraft> {
        Binding(
            get: {
                if id == newSnippet.original.id { return newSnippet }
                return host.records.snippetDrafts[id] ?? SnippetDraft(host.snippets.first { $0.id == id } ?? SnippetEntry(id: id, trigger: "", expansion: ""))
            },
            set: { if id == newSnippet.original.id { newSnippet = $0 } else { host.records.snippetDrafts[id] = $0.isChanged ? $0 : nil } }
        )
    }

    private func closeSnippet(_ id: String) {
        page = nil
        host.records.snippetDrafts[id] = nil
        if id == newSnippet.original.id { newSnippet = SnippetDraft(SnippetEntry(trigger: "", expansion: ""), isNew: true) }
    }

    private func delete(_ entry: SnippetEntry) {
        host.records.delete(entry)
        if openSnippetID == entry.id { page = nil } // The edit waits, so Undo brings it back too.
    }

    // MARK: Styles

    private var openStyleID: String? {
        if case .style(let id) = page { id } else { nil }
    }

    /// An edit that waits here, or the saved style as it is now.
    private func styleDraft(_ id: String) -> Binding<StyleDraft> {
        Binding(
            get: {
                if id == newStyle.original.id { return newStyle }
                return host.records.styleDrafts[id] ?? StyleDraft(host.tones.first { $0.id == id } ?? ToneProfile(id: id, name: "", instructions: ""))
            },
            set: { if id == newStyle.original.id { newStyle = $0 } else { host.records.styleDrafts[id] = $0.isChanged ? $0 : nil } }
        )
    }

    private func closeStyle(_ id: String) {
        page = nil
        host.records.styleDrafts[id] = nil
        if id == newStyle.original.id { newStyle = .new() }
    }

    private func delete(_ style: ToneProfile) {
        host.records.delete(style)
        if openStyleID == style.id { page = nil } // The edit waits, so Undo brings it back too.
    }

    /// Whether the page has anything to show. A style without an edit can be deleted on another device.
    private func isStyleThere(_ id: String) -> Bool {
        id == newStyle.original.id || host.records.styleDrafts[id] != nil || host.tones.contains { $0.id == id }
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
        case .snippet(let id):
            SnippetEditorView(draft: draft(id), existing: host.shownSnippets, save: host.saveSnippet,
                              delete: delete, close: { closeSnippet(id) })
                .id(id)
                .navigationTitle(id == newSnippet.original.id ? "New Snippet" : "Snippet")
        case .style(let id) where isStyleThere(id):
            StyleEditorView(draft: styleDraft(id), saved: host.shownStyles.first { $0.id == id }, save: host.saveStyle,
                            delete: delete, close: { closeStyle(id) })
                .id(id)
                .navigationTitle(id == newStyle.original.id ? "New Style" : "Style")
        case nil, .style:
            ContentUnavailableView(part.choosePrompt, systemImage: "character.book.closed")
        }
    }
}

private extension MyVoiceTab.Part {
    var addTitle: String {
        switch self {
        case .words: "Add Word"
        case .snippets: "Add Snippet"
        case .styles: "Add Style"
        }
    }

    var choosePrompt: String {
        switch self {
        case .words: "Choose a word"
        case .snippets: "Choose a snippet"
        case .styles: "Choose a style"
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
#endif
