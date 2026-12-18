import SwiftUI

/// The caller supplies the active person's database and refreshes its own observable state.
public struct PersonalLibraryView: View {
    private let database: FlowDatabase
    private let entries: [SnippetEntry]
    private let save: (SnippetEntry) -> Bool
    private let delete: (SnippetEntry) -> Void
    private let reload: () -> Void
    @State private var query = ""
    @State private var favorites = false
    @State private var editor: SnippetEntry?
    @State private var importing = false
    @State private var deleting: SnippetEntry?
    @State private var typedEnabled = false
    @State private var message: String?

    public init(database: FlowDatabase, entries: [SnippetEntry], save: @escaping (SnippetEntry) -> Bool,
                delete: @escaping (SnippetEntry) -> Void, reload: @escaping () -> Void) {
        self.database = database
        self.entries = entries
        self.save = save
        self.delete = delete
        self.reload = reload
    }

    private var filtered: [SnippetEntry] {
        entries.filter { entry in
            (!favorites || entry.starred) && (query.isEmpty ||
                entry.trigger.localizedCaseInsensitiveContains(query) ||
                (entry.sensitive != true && entry.expansion.localizedCaseInsensitiveContains(query)))
        }.sorted {
            if $0.starred != $1.starred { return $0.starred }
            return $0.trigger.localizedStandardCompare($1.trigger) == .orderedAscending
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Personal snippets").font(.title2.bold())
                Spacer()
                Button("Add", systemImage: "plus") { editor = SnippetEntry(trigger: "", expansion: "") }
            }
            HStack {
                TextField("Search snippets", text: $query)
                    .textFieldStyle(.roundedBorder)
                Toggle("Favorites", isOn: $favorites).toggleStyle(.button)
            }
            #if os(iOS)
            Toggle("Typed expansion", isOn: Binding(get: { typedEnabled }, set: { value in
                do {
                    try database.setSettings([SnippetExpansion.typedEnabledSetting: value ? "true" : "false"])
                    typedEnabled = value
                } catch { message = "Could not save the typed expansion setting." }
            }))
            Text("Type ;trigger followed by a space to expand. One-letter triggers require the same prefix.")
                .font(.caption).foregroundStyle(.secondary)
            #else
            Text("Speak a trigger during dictation. Verbatim mode keeps the spoken phrase unchanged.")
                .font(.caption).foregroundStyle(.secondary)
            #endif
            if filtered.isEmpty {
                Text(query.isEmpty && !favorites ? "No snippets yet." : "No matching snippets.")
                    .foregroundStyle(.secondary)
            }
            ForEach(filtered) { entry in
                HStack(alignment: .top, spacing: 12) {
                    Button {
                        var copy = entry
                        copy.starred.toggle()
                        copy.updatedAt = Date()
                        if !save(copy) { message = "Could not update favorite." }
                    } label: {
                        Image(systemName: entry.starred ? "star.fill" : "star")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(entry.starred ? "Remove favorite" : "Add favorite")
                    Button { editor = entry } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(entry.trigger).font(.headline)
                                if entry.quickText == true {
                                    Text("Quick Text").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Text(entry.sensitive == true ? "••••••••" : entry.expansion)
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                    Button(role: .destructive) { deleting = entry } label: {
                        Image(systemName: "trash")
                    }.buttonStyle(.borderless).accessibilityLabel("Delete \(entry.trigger)")
                }
                Divider()
            }
            Button("Preview CSV import") { importing = true }
        }
        .tint(.teal)
        .onAppear { typedEnabled = database.getSettingBool(SnippetExpansion.typedEnabledSetting, default: false) }
        .sheet(item: $editor) { entry in
            SnippetEditor(entry: entry, existing: entries) { updated in
                if save(updated) { editor = nil; return true }
                message = "Could not save the snippet."
                return false
            }
        }
        .sheet(isPresented: $importing) {
            SnippetImportView(database: database) { reload(); importing = false }
        }
        .confirmationDialog("Delete this snippet?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible) {
            if let entry = deleting {
                Button("Delete \(entry.trigger)", role: .destructive) { delete(entry); deleting = nil }
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        }
        .alert("Personal snippets", isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } }
        )) { Button("OK") { message = nil } } message: { Text(message ?? "") }
    }
}

private struct SnippetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var entry: SnippetEntry
    let existing: [SnippetEntry]
    let save: (SnippetEntry) -> Bool
    @State private var reveal = false
    @State private var testing = false
    @State private var testText = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Trigger", text: $entry.trigger)
                Toggle("Sensitive content", isOn: Binding(get: { entry.sensitive == true }, set: {
                    entry.sensitive = $0; reveal = false
                }))
                if entry.sensitive == true && !reveal {
                    SecureField("Expansion", text: $entry.expansion)
                } else {
                    TextField("Expansion", text: $entry.expansion, axis: .vertical)
                        .lineLimit(3...10)
                }
                if entry.sensitive == true {
                    Button(reveal ? "Hide content" : "Reveal content") { reveal.toggle() }
                }
                Toggle("Quick Text", isOn: Binding(get: { entry.quickText == true }, set: { entry.quickText = $0 }))
                Text("Expand this trigger when typed as a standalone word followed by a space or punctuation. Use at least two letters or numbers.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Favorite", isOn: $entry.starred)
                Toggle("Date and time helpers", isOn: Binding(get: { entry.templatesEnabled == true },
                                                            set: { entry.templatesEnabled = $0 }))
                if entry.templatesEnabled == true {
                    Text("Use {{date}}, {{time}} or {{datetime}}. Other text stays unchanged.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(testing ? "Hide test" : "Test expansion") { testing.toggle() }
                if testing {
                    if entry.sensitive == true && !reveal {
                        Text("Reveal content to preview this expansion.").foregroundStyle(.secondary)
                    } else {
                        Text(SnippetExpansion.render(entry)).textSelection(.enabled)
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Edit snippet")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var updated = entry
                        updated.trigger = updated.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
                        let key = SnippetCSV.normalizedTrigger(updated.trigger)
                        guard !key.isEmpty, !updated.expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            error = "Enter a trigger and expansion."; return
                        }
                        guard updated.quickText != true || SnippetExpansion.isQuickTextTrigger(updated.trigger) else {
                            error = "Quick Text needs at least two letters or numbers with no spaces or symbols."; return
                        }
                        guard !existing.contains(where: { $0.id != updated.id && SnippetCSV.normalizedTrigger($0.trigger) == key }) else {
                            error = "This trigger already exists."; return
                        }
                        updated.updatedAt = Date()
                        _ = save(updated)
                    }
                }
            }
        }
        .tint(.teal)
    }
}

private struct SnippetImportView: View {
    @Environment(\.dismiss) private var dismiss
    let database: FlowDatabase
    let completed: () -> Void
    @State private var csv = ""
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
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Import snippets")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { csv = ""; dismiss() } } }
        }
        .tint(.teal)
    }
}
