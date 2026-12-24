import SwiftUI

/// The choices inside every style menu: the keyboard, the Mac pill and iPhone notes.
public struct StyleMenuItems: View {
    private let styles: [ToneProfile]
    private let selected: String
    private let first: Int
    private let pick: (String) -> Void
    private let makeDefault: (() -> Void)?

    /// `makeDefault` adds "Always use …" while the picked style is not the default yet. `first` is how many
    /// show at once, for a menu that has to fit inside the keyboard. The rest are under "More styles".
    public init(styles: [ToneProfile], selected: String, first: Int = .max, pick: @escaping (String) -> Void, makeDefault: (() -> Void)? = nil) {
        self.styles = styles
        self.selected = selected
        self.first = first
        self.pick = pick
        self.makeDefault = makeDefault
    }

    /// The styles to show at once and the rest. The one in use is always in sight.
    static func split(_ styles: [ToneProfile], selected: String, first: Int) -> (shown: [ToneProfile], more: [ToneProfile]) {
        // "More" with a single style in it saves nothing.
        guard styles.count > first, styles.count - first > 1 else { return (styles, []) }
        var shown = Array(styles.prefix(first)), more = Array(styles.dropFirst(first))
        if let index = more.firstIndex(where: { $0.id == selected }) { shown.append(more.remove(at: index)) }
        return (shown, more)
    }

    public var body: some View {
        let (shown, more) = Self.split(styles, selected: selected, first: first)
        if let makeDefault, let name = styles.first(where: { $0.id == selected })?.name {
            Button("Always use \(name)", systemImage: "pin", action: makeDefault)
            Divider()
        }
        rows(shown)
        if !more.isEmpty { Menu("More styles") { rows(more) } }
    }

    private func rows(_ styles: [ToneProfile]) -> some View {
        ForEach(styles) { style in
            Toggle(style.name, isOn: Binding(get: { style.id == selected }, set: { _ in pick(style.id) }))
        }
    }
}

/// All styles, to open, reorder, hide or add. Both apps show it in their settings.
public struct StyleListView: View {
    private let database: FlowDatabase
    private let changed: () -> Void
    @State private var styles: [ToneProfile] = []
    @State private var hearsStructurePrompt = false
    @State private var editing: ToneProfile?
    @State private var error: String?

    /// `changed` runs after a save, for the app to sync and refresh its own lists.
    public init(database: FlowDatabase, changed: @escaping () -> Void = {}) {
        self.database = database
        self.changed = changed
    }

    public var body: some View {
        List {
            if let error { Text(error).foregroundStyle(FlowTheme.failure) }
            Section {
                rows(styles.filter(\.isForSpeaking))
            } footer: {
                Text("Drag to change the order in menus.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("For selected or saved text") {
                rows(styles.filter { !$0.isForSpeaking })
            }
            Toggle(isOn: Binding(get: { hearsStructurePrompt }, set: { on in save { try database.setHearsStructurePrompt(on) } })) {
                Text("Listen for “structure prompt:”")
                Text("Say it first to write one dictation as an AI prompt.").font(.footnote).foregroundStyle(.secondary)
            }
            Button("New style", systemImage: "plus") {
                editing = ToneProfile(name: "", instructions: "", freedom: .reword)
            }
            .frame(minHeight: 32)
        }
        .navigationTitle("Styles")
        .onAppear(perform: load)
        .sheet(item: $editing) { style in
            StyleEditor(style: style, isNew: !styles.contains { $0.id == style.id }) { edited, opened in
                save { try edited.deletedAt == nil ? database.saveStyle(edited, openedAs: opened) : database.deleteStyle(edited) }
            }
        }
    }

    private func rows(_ part: [ToneProfile]) -> some View {
        ForEach(part) { style in
            Button { editing = style } label: { row(style) }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(style.isShownInPickers ? "Hide from menus" : "Show in menus") { setHidden(style, style.isShownInPickers) }
                }
        }
        .onMove { from, to in
            var ids = part.map(\.id)
            ids.move(fromOffsets: from, toOffset: to)
            // The other part keeps its order, after the styles for speaking.
            let others = styles.map(\.id).filter { !ids.contains($0) }
            let isSpeaking = part.first?.isForSpeaking ?? true
            save { try database.reorderStyles(isSpeaking ? ids + others : others + ids) }
        }
    }

    private func row(_ style: ToneProfile) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(style.name)
                Text(style.summary?.isEmpty == false ? style.summary! : style.instructions)
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if !style.isShownInPickers { Text("Hidden").font(.footnote).foregroundStyle(.secondary) }
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func setHidden(_ style: ToneProfile, _ hidden: Bool) {
        save { try database.setStyleHidden(style.id, hidden) }
    }

    private func load() {
        styles = database.listTones()
        hearsStructurePrompt = database.hearsStructurePrompt
    }

    private func save(_ change: () throws -> Void) {
        do {
            try change()
            error = nil
            changed()
        } catch { self.error = "This change could not be saved. \(error.localizedDescription)" }
        load()
    }
}

/// One style: what it is for, how far it may go, and what it is told.
public struct StyleEditor: View {
    let isNew: Bool
    /// Gets the style as edited and as it was when the editor opened.
    let save: (ToneProfile, ToneProfile) -> Void
    @State private var opened: ToneProfile?
    @State private var style: ToneProfile
    @State private var summary: String
    @State private var before: String
    @State private var after: String
    @State private var freedom: StyleFreedom
    @State private var shown: Bool
    @State private var forSelections: Bool
    @State private var confirmsDelete = false
    @Environment(\.dismiss) private var dismiss

    public init(style: ToneProfile, isNew: Bool, save: @escaping (ToneProfile, ToneProfile) -> Void) {
        self.isNew = isNew
        self.save = save
        _style = State(initialValue: style)
        _summary = State(initialValue: style.summary ?? "")
        _before = State(initialValue: style.exampleBefore ?? "")
        _after = State(initialValue: style.exampleAfter ?? "")
        _freedom = State(initialValue: style.allowedFreedom)
        _shown = State(initialValue: style.isShownInPickers)
        _forSelections = State(initialValue: !style.isForSpeaking)
    }

    private var isExact: Bool { style.id == ToneProfile.exactID }
    private var isComplete: Bool {
        ![style.name, isExact ? "-" : style.instructions].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $style.name)
                    long("What it is for", $summary)
                    Toggle("Show in menus", isOn: $shown)
                    if !isExact, style.id != ToneProfile.automaticID {
                        Toggle("Only for selected or saved text", isOn: $forSelections)
                            .onChange(of: forSelections) { if !forSelections, freedom == .extend { freedom = .reword } }
                    }
                }
                if !isExact {
                    Section {
                        Picker("May change", selection: $freedom) {
                            ForEach(StyleFreedom.allCases.filter { $0 != .exact && ($0 != .extend || forSelections) }, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        // A row, because a Mac form aligns footers to the right.
                        Text(freedom.explanation + (forSelections ? " You see the result before it replaces anything."
                            : " Names, numbers, dates and links always stay. If one changes, you get your own words."))
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Section("Instructions") {
                        long("How it should sound", $style.instructions, lines: 3...12)
                    }
                }
                Section("Example") {
                    long("You say", $before)
                    long("It writes", $after)
                }
                if let original = ToneProfile.original(id: style.id) {
                    Button("Restore original") { restore(original) }
                } else if !isNew {
                    Button("Delete style", role: .destructive) { confirmsDelete = true }
                }
            }
            .formStyle(.grouped)
            .multilineTextAlignment(.leading)
            .navigationTitle(isNew ? "New style" : "Edit style")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { finish() }.disabled(!isComplete) }
            }
            .confirmationDialog("Delete \(style.name)?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    style.deletedAt = Date()
                    finish()
                }
            } message: { Text("Apps and defaults that use it go back to Automatic.") }
        }
        .onAppear { if opened == nil { opened = result } }
        #if os(macOS)
        .frame(width: 480, height: 560)
        #endif
    }

    /// Text of more than a few words, under its label and from the leading edge.
    private func long(_ label: String, _ text: Binding<String>, lines: ClosedRange<Int> = 1...6) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(label, text: text, prompt: Text(verbatim: ""), axis: .vertical)
                .labelsHidden()
                .lineLimit(lines)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func restore(_ original: ToneProfile) {
        style.name = original.name
        style.instructions = original.instructions
        summary = original.summary ?? ""
        before = original.exampleBefore ?? ""
        after = original.exampleAfter ?? ""
        freedom = original.allowedFreedom
        shown = original.isShownInPickers
        forSelections = !original.isForSpeaking
    }

    private func finish() {
        save(result, opened ?? result)
        dismiss()
    }

    private var result: ToneProfile {
        var style = style
        // Empty text is saved as empty, because nil means "keep what was there".
        style.summary = summary
        style.exampleBefore = before
        style.exampleAfter = after
        style.freedom = isExact ? .exact : freedom
        style.isHidden = !shown
        style.isForSelections = forSelections
        return style
    }
}
