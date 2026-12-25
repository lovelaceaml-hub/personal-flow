import SwiftUI

/// The caller supplies the active person's database and refreshes its own observable state.
public struct PersonalLibraryView: View {
    private let database: FlowDatabase
    private let entries: [SnippetEntry]
    private let selected: String?
    private let save: (SnippetDraft, Bool) -> RecordsModel.SnippetResult
    private let search: Binding<String>?
    private let closesSheets: Bool
    private let willImport: () -> Void
    private let delete: (SnippetEntry) -> Void
    private let reload: () -> Void
    private let edit: (SnippetEntry) -> Void
    @State private var query = ""
    @State private var favorites = false
    @State private var importing = false
    /// Here, so that text pasted for an import is still there when a dictation closed the sheet.
    @State private var importText = ""
    @State private var typedEnabled = false
    @State private var message: String?

    /// `edit` opens a snippet in the caller's own page. `selected` marks the one open beside the list. With
    /// `search` the caller shows the search field, above the list like the others. `closesSheets` is true while
    /// a dictation runs, because a sheet would hide that the microphone is on.
    public init(database: FlowDatabase, entries: [SnippetEntry], selected: String? = nil, search: Binding<String>? = nil,
                closesSheets: Bool = false,
                save: @escaping (SnippetDraft, Bool) -> RecordsModel.SnippetResult, willImport: @escaping () -> Void = {},
                delete: @escaping (SnippetEntry) -> Void, reload: @escaping () -> Void, edit: @escaping (SnippetEntry) -> Void) {
        self.database = database
        self.entries = entries
        self.selected = selected
        self.search = search
        self.closesSheets = closesSheets
        self.willImport = willImport
        self.save = save
        self.delete = delete
        self.reload = reload
        self.edit = edit
    }

    private var filtered: [SnippetEntry] {
        let query = search?.wrappedValue ?? query
        return entries.filter { entry in
            (!favorites || entry.starred) && (query.isEmpty ||
                entry.trigger.localizedCaseInsensitiveContains(query) ||
                (entry.sensitive != true && entry.expansion.localizedCaseInsensitiveContains(query)))
        }.sorted {
            if $0.starred != $1.starred { return $0.starred }
            return $0.trigger.localizedStandardCompare($1.trigger) == .orderedAscending
        }
    }

    public var body: some View {
        List {
            if !entries.isEmpty && search != nil {
                Toggle("Favorites only", isOn: $favorites)
            } else if !entries.isEmpty {
                HStack {
                    TextField("Find a snippet", text: $query)
                    Toggle("Favorites", isOn: $favorites).toggleStyle(.button).controlSize(.small)
                }
            }
            Section {
                if filtered.isEmpty {
                    Text(entries.isEmpty ? "A snippet turns a short trigger into longer text." : "No matching snippets.")
                        .foregroundStyle(.secondary)
                }
                ForEach(filtered) { entry in
                    HStack(spacing: 0) {
                        // The menu belongs to the button. Around it, a long press only opens the snippet.
                        Button { edit(entry) } label: { label(entry) }.buttonStyle(.plain)
                            .contextMenu {
                                Button("Edit") { edit(entry) }
                                Button("Delete", role: .destructive) { delete(entry) }
                            }
                        Button { star(entry) } label: {
                            Image(systemName: entry.starred ? "star.fill" : "star")
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(entry.starred ? "Remove favorite" : "Add favorite")
                    }
                    .selectedRow(selected == entry.id)
                    .swipeActions { Button("Delete", role: .destructive) { delete(entry) }.tint(FlowTheme.deleteSwipe) }
                }
            } footer: {
                #if os(macOS)
                Text("Say a trigger while you dictate. The Exact words style keeps the spoken words.")
                #endif
            }
            #if os(iOS)
            Section {
                Toggle("Expand while typing", isOn: Binding(get: { typedEnabled }, set: { value in
                    do {
                        try database.setSettings([SnippetExpansion.typedEnabledSetting: value ? "true" : "false"])
                        typedEnabled = value
                    } catch { message = "This setting could not be saved." }
                }))
            } footer: {
                Text("Type ; and the trigger, then a space.")
            }
            #endif
            Section { Button("Import from CSV") {
                willImport()
                importing = true
            } }
        }
        .onAppear { typedEnabled = database.getSettingBool(SnippetExpansion.typedEnabledSetting, default: false) }
        .onChange(of: closesSheets) { _, closes in if closes { importing = false } }
        .sheet(isPresented: $importing, onDismiss: { if !closesSheets { importText = "" } }) {
            SnippetImportView(database: database, csv: $importText) { reload(); importing = false }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func label(_ entry: SnippetEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(entry.trigger).fontWeight(.semibold)
                if entry.quickText == true {
                    Text("Quick Text").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text(entry.sensitive == true ? "••••••••" : entry.expansion)
                .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func star(_ entry: SnippetEntry) {
        var copy = SnippetDraft(entry)
        copy.edited.starred.toggle()
        if save(copy, false) != .saved { message = "The favorite could not be saved." }
    }
}

/// Edits one snippet on the caller's page. The caller owns the draft, so it survives a change of layout.
public struct SnippetEditorView: View {
    @Binding private var draft: SnippetDraft
    private let existing: [SnippetEntry]
    private let save: (SnippetDraft, Bool) -> RecordsModel.SnippetResult
    private let delete: (SnippetEntry) -> Void
    private let close: () -> Void
    @State private var reveal = false
    @State private var testing = false
    @State private var confirmDelete = false
    @State private var isAsking = false
    @State private var error: String?

    /// `delete` closes the page too, and keeps the edit until the delete is carried out.
    public init(draft: Binding<SnippetDraft>, existing: [SnippetEntry], save: @escaping (SnippetDraft, Bool) -> RecordsModel.SnippetResult,
                delete: @escaping (SnippetEntry) -> Void, close: @escaping () -> Void) {
        _draft = draft
        self.existing = existing
        self.save = save
        self.delete = delete
        self.close = close
    }

    private var entry: SnippetEntry {
        get { draft.edited }
        nonmutating set { draft.edited = newValue }
    }

    /// The version in the library now, which another device or the list may have changed since the edit began.
    private var saved: SnippetEntry? { existing.first { $0.id == entry.id } }

    public var body: some View {
        Form {
            Section {
                TextField("Trigger", text: $draft.edited.trigger)
                if entry.sensitive == true && !reveal {
                    SecureField("Text", text: $draft.edited.expansion)
                } else {
                    TextField("Text", text: $draft.edited.expansion, axis: .vertical).lineLimit(3...10)
                }
                if entry.sensitive == true {
                    Button(reveal ? "Hide text" : "Show text") { reveal.toggle() }
                }
            } footer: {
                if let error { Text(error).foregroundStyle(FlowTheme.failure) }
            }
            Section {
                Toggle("Hide the text in lists", isOn: Binding(get: { entry.sensitive == true }, set: {
                    entry.sensitive = $0; reveal = false
                }))
                Toggle("Favorite", isOn: $draft.edited.starred)
                Toggle("Quick Text", isOn: Binding(get: { entry.quickText == true }, set: { entry.quickText = $0 }))
            } footer: {
                Text("Quick Text expands the trigger when you type it as a word of its own. It needs at least two letters or numbers.")
            }
            Section {
                Toggle("Fill in dates and times", isOn: Binding(get: { entry.templatesEnabled == true },
                                                              set: { entry.templatesEnabled = $0 }))
                Button(testing ? "Hide test" : "Test") { testing.toggle() }
                if testing {
                    if entry.sensitive == true && !reveal {
                        Text("Show the text to test it.").foregroundStyle(.secondary)
                    } else {
                        Text(SnippetExpansion.render(entry)).textSelection(.enabled)
                    }
                }
            } footer: {
                if entry.templatesEnabled == true { Text("Use {{date}}, {{time}} or {{datetime}}.") }
            }
            Section {
                Button("Save") { commit() }.disabled(entry.trigger.isEmpty || entry.expansion.isEmpty)
                Button("Cancel", action: close)
                if saved != nil { Button("Delete Snippet", role: .destructive) { confirmDelete = true } }
            }
        }
        .confirmationDialog("Delete this snippet?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Snippet", role: .destructive) {
                delete(saved ?? entry)
            }
        }
        .confirmationDialog(saved == nil ? "This snippet was deleted on another device" : "This snippet changed since you opened it",
                            isPresented: $isAsking, titleVisibility: .visible) {
            Button(saved == nil ? "Save It Again" : "Keep My Version") { commit(overriding: true) }
            Button(saved == nil ? "Drop My Edit" : "Use the Newer Version", role: .destructive) {
                if let saved { draft = SnippetDraft(saved) } else { close() }
            }
        } message: {
            if saved != nil { Text("It was edited on another device. Your version would replace that text.") }
        }
    }

    private func commit(overriding: Bool = false) {
        entry.trigger = entry.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        let updated = entry
        let key = SnippetCSV.normalizedTrigger(updated.trigger)
        guard !key.isEmpty, !updated.expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error = "Enter a trigger and its text."; return
        }
        guard updated.quickText != true || SnippetExpansion.isQuickTextTrigger(updated.trigger) else {
            error = "Quick Text needs at least two letters or numbers with no spaces or symbols."; return
        }
        guard !existing.contains(where: { $0.id != updated.id && SnippetCSV.normalizedTrigger($0.trigger) == key }) else {
            error = "This trigger already exists."; return
        }
        switch save(draft, overriding) {
        case .saved: close()
        case .conflict: isAsking = true
        case .failed: error = "The snippet could not be saved. Try again."
        }
    }
}

private struct SnippetImportView: View {
    @Environment(\.dismiss) private var dismiss
    let database: FlowDatabase
    @Binding var csv: String
    let completed: () -> Void
    @State private var rows: [SnippetCSV.Row] = []
    @State private var snapshot: [SnippetEntry] = []
    @State private var replacements = Set<Int>()
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("CSV") {
                    Text("Paste CSV with trigger and expansion headers.")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("trigger,expansion", text: $csv, axis: .vertical)
                        .lineLimit(4...10)
                        .onChange(of: csv) { _, _ in rows = []; replacements = [] }
                    Button("Preview import") {
                        do {
                            snapshot = database.listSnippets()
                            rows = try SnippetCSV.preview(csv, existing: snapshot)
                            replacements = []; error = nil
                        } catch { rows = []; self.error = error.localizedDescription }
                    }
                }
                if !rows.isEmpty {
                    Section("Review changes") {
                        ForEach(rows) { row in
                            VStack(alignment: .leading) {
                                Text("Row \(row.id) · \(row.trigger.isEmpty ? "Missing trigger" : row.trigger)")
                                Text(row.status.rawValue).font(.caption).foregroundStyle(.secondary)
                                if row.status == .conflict && row.entry != nil {
                                    if snapshot.contains(where: { $0.id == row.entry?.id && $0.quickText == true }) {
                                        Text("Replacing this expansion turns off Quick Text until you enable it again.")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Toggle("Replace existing expansion", isOn: Binding(
                                        get: { replacements.contains(row.id) },
                                        set: { if $0 { replacements.insert(row.id) } else { replacements.remove(row.id) } }
                                    ))
                                }
                            }
                        }
                        Button("Import selected changes") {
                            let changes = rows.compactMap { row -> SnippetEntry? in
                                if row.status == .add || (row.status == .conflict && replacements.contains(row.id)) { return row.entry }
                                return nil
                            }
                            do {
                                try database.importSnippets(changes, expected: snapshot)
                                csv = ""
                                completed()
                            } catch { self.error = error.localizedDescription }
                        }
                        .disabled(!rows.contains { $0.status == .add || replacements.contains($0.id) })
                    }
                }
                if let error { Text(error).foregroundStyle(FlowTheme.failure) }
            }
            .navigationTitle("Import snippets")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { csv = ""; dismiss() } } }
        }
    }
}
