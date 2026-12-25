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

/// All styles, to open, reorder, hide or delete, as sections of the caller's list. Both apps show it under Writing.
public struct StyleSections: View {
    private let model: RecordsModel
    private let styles: [ToneProfile]
    private let selected: String?
    private let current: Current?
    private let delete: (ToneProfile) -> Void
    private let open: (ToneProfile) -> Void

    /// The styles in use, and what a tap on another one does. The page then opens from the arrow.
    public struct Current {
        let uses: [String: String]
        let pick: (ToneProfile) -> Void

        /// `uses` says where a style is in use, by its id. Empty words mean everywhere.
        public init(uses: [String: String], pick: @escaping (ToneProfile) -> Void) {
            self.uses = uses
            self.pick = pick
        }
    }

    /// `styles` leaves out one that waits for its delete. `selected` marks the one open beside the list. `delete`
    /// also closes its page, so that nothing is saved over a style that is going.
    public init(model: RecordsModel, styles: [ToneProfile], selected: String? = nil, current: Current? = nil,
                delete: @escaping (ToneProfile) -> Void, open: @escaping (ToneProfile) -> Void) {
        self.model = model
        self.styles = styles
        self.selected = selected
        self.current = current
        self.delete = delete
        self.open = open
    }

    public var body: some View {
        Section {
            rows(styles.filter(\.isForSpeaking))
        } header: {
            #if os(macOS)
            Text("Styles") // On iPhone the page has this name already.
            #endif
        } footer: {
            #if os(macOS)
            Text("Right-click a style to move, hide or edit it.").font(.footnote.weight(.regular))
            #else
            Text("Hold a style to move, hide or edit it.")
            #endif
        }
        Section("For selected or saved text") {
            rows(styles.filter { !$0.isForSpeaking })
        }
    }

    private func rows(_ part: [ToneProfile]) -> some View {
        ForEach(part) { style in
            let isOwn = ToneProfile.original(id: style.id) == nil
            let hide = style.isShownInPickers ? "Hide from menus" : "Show in menus"
            // The menu belongs to the button. Around it, a long press only opens the style.
            HStack(spacing: 0) {
                Button { tap(style) } label: { label(style) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Edit") { open(style) }
                        // Also for VoiceOver and the keyboard, where nothing can be dragged.
                        Button("Move Up") { move(style, in: part, by: -1) }.disabled(style.id == part.first?.id)
                        Button("Move Down") { move(style, in: part, by: 1) }.disabled(style.id == part.last?.id)
                        Button(hide) { model.setHidden(style, style.isShownInPickers) }
                        if isOwn { Button("Delete", role: .destructive) { delete(style) } }
                    }
                if current != nil { OpenArrow(label: "Edit \(style.name)") { open(style) } }
            }
                .selectedRow(selected == style.id)
                .swipeActions {
                    if isOwn { Button("Delete", role: .destructive) { delete(style) }.tint(FlowTheme.deleteSwipe) }
                    Button(style.isShownInPickers ? "Hide" : "Show") { model.setHidden(style, style.isShownInPickers) }
                }
        }
        .onMove { from, to in
            var ids = part.map(\.id)
            ids.move(fromOffsets: from, toOffset: to)
            model.reorderStyles(ids)
        }
    }

    private func move(_ style: ToneProfile, in part: [ToneProfile], by step: Int) {
        var ids = part.map(\.id)
        guard let index = ids.firstIndex(of: style.id), ids.indices.contains(index + step) else { return }
        ids.swapAt(index, index + step)
        model.reorderStyles(ids)
    }

    private func tap(_ style: ToneProfile) {
        if let current, style.isForSpeaking { current.pick(style) } else { open(style) }
    }

    private func label(_ style: ToneProfile) -> some View {
        let use = current?.uses[style.id]
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(style.name).fontWeight(current == nil ? .regular : .semibold)
                Text(style.summary?.isEmpty == false ? style.summary! : style.instructions)
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                if current != nil, let example = style.exampleAfter, !example.isEmpty { StyleExample(before: style.exampleBefore ?? "", after: example) }
            }
            Spacer(minLength: 0)
            if !style.isShownInPickers { Text("Hidden").font(.footnote).foregroundStyle(.secondary) }
            if let use {
                HStack(spacing: 4) {
                    if !use.isEmpty { Text(use).font(.footnote) }
                    Image(systemName: "checkmark").fontWeight(.semibold).accessibilityLabel("In use")
                }
                .foregroundStyle(.tint)
            }
        }
        .padding(.vertical, current == nil ? 0 : 4)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(use == nil ? [] : .isSelected)
    }
}

/// The same words, as they were said and as the style writes them.
private struct StyleExample: View {
    let before: String
    let after: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !before.isEmpty { Text("“\(before)”").foregroundStyle(.secondary).lineLimit(2).accessibilityLabel("You say: \(before)") }
            Text(after).lineLimit(4).accessibilityLabel("It writes: \(after)")
        }
        .font(.footnote)
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Capsule().fill(.separator).frame(width: 2) }
        .padding(.top, 4)
    }
}

/// Opens the page of a row whose tap does something else.
public struct OpenArrow: View {
    private let label: String
    private let action: () -> Void

    public init(label: String, action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: FlowTheme.target, height: FlowTheme.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

/// Edits one style on the caller's page: what it is for, how far it may go, and what it is told. The caller owns
/// the draft, so it survives a change of layout.
public struct StyleEditorView: View {
    @Binding private var draft: StyleDraft
    private let saved: ToneProfile?
    private let save: (StyleDraft, Bool) -> RecordsModel.SnippetResult
    private let delete: (ToneProfile) -> Void
    private let close: () -> Void
    @State private var confirmsDelete = false
    @State private var isAsking = false
    @State private var error: String?

    /// `saved` is the version in the library now, which the list or another device may have changed since the edit
    /// began. `delete` closes the page too, and keeps the edit until the delete is carried out.
    public init(draft: Binding<StyleDraft>, saved: ToneProfile?, save: @escaping (StyleDraft, Bool) -> RecordsModel.SnippetResult,
                delete: @escaping (ToneProfile) -> Void, close: @escaping () -> Void) {
        _draft = draft
        self.saved = saved
        self.save = save
        self.delete = delete
        self.close = close
    }

    private var style: ToneProfile { draft.edited }
    private var isExact: Bool { style.id == ToneProfile.exactID }
    private var forSelections: Bool { !style.isForSpeaking }
    private var isComplete: Bool {
        ![style.name, isExact ? "-" : style.instructions].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public var body: some View {
        Form {
            Section {
                TextField("Name", text: $draft.edited.name)
                long("What it is for", optional(\.summary))
                Toggle("Show in menus", isOn: Binding(get: { style.isShownInPickers }, set: { draft.edited.isHidden = !$0 }))
                if !isExact, style.id != ToneProfile.automaticID {
                    Toggle("Only for selected or saved text", isOn: Binding(get: { forSelections }, set: {
                        draft.edited.isForSelections = $0
                        if !$0, style.allowedFreedom == .extend { draft.edited.freedom = .reword }
                    }))
                }
            }
            if !isExact {
                Section {
                    let choices = StyleFreedom.allCases.filter {
                        $0 != .exact && (forSelections || $0 == .light || ($0 != .extend && ToneProfile.mayRewrite(style.id)))
                    }
                    if choices.count > 1 {
                        Picker("May change", selection: Binding(get: { style.allowedFreedom }, set: { draft.edited.freedom = $0 })) {
                            ForEach(choices, id: \.self) { Text($0.displayName).tag($0) }
                        }
                    }
                    // A row, because a Mac form aligns footers to the right.
                    Text(style.allowedFreedom.explanation + (forSelections ? Self.whenSelected
                        : style.rewrites ? " If a number or link changes, you get your own words. Other mistakes can get through, so read the result."
                        : " If a number, link, quote or \u{201C}not\u{201D} changes, you get your own words."))
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Section("Instructions") {
                    long("How it should sound", $draft.edited.instructions, lines: 3...12)
                }
            }
            Section("Example") {
                long("You say", optional(\.exampleBefore))
                long("It writes", optional(\.exampleAfter))
            }
            Section {
                Button("Save") { commit() }.disabled(!isComplete)
                Button("Cancel", action: close)
                if let original = ToneProfile.original(id: style.id) {
                    Button("Restore Original") { restore(original) }
                } else if saved != nil {
                    Button("Delete Style", role: .destructive) { confirmsDelete = true }
                }
            }
        }
        .alert("Not saved", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
        .confirmationDialog("Delete this style?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete Style", role: .destructive) { delete(saved ?? style) }
        } message: { Text("Apps and defaults that use it go back to Automatic.") }
        .confirmationDialog(saved == nil ? "This style was deleted on another device" : "This style changed since you opened it",
                            isPresented: $isAsking, titleVisibility: .visible) {
            Button(saved == nil ? "Save It Again" : "Keep My Version") { commit(overriding: true) }
            Button(saved == nil ? "Drop My Edit" : "Use the Newer Version", role: .destructive) {
                if let saved { draft = StyleDraft(saved) } else { close() }
            }
        } message: {
            if saved != nil { Text("The same part was edited somewhere else. Your version would replace it.") }
        }
    }

    private func optional(_ key: WritableKeyPath<ToneProfile, String?>) -> Binding<String> {
        // Emptied text is saved as empty, because nil means "keep what was there".
        Binding(get: { style[keyPath: key] ?? "" }, set: { draft.edited[keyPath: key] = $0 })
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

    private static var whenSelected: String {
        #if os(macOS)
        " Voice Edit replaces the text at once. Elsewhere you see the result first."
        #else
        " You see the result before it replaces anything."
        #endif
    }

    private func restore(_ original: ToneProfile) {
        draft.edited.name = original.name
        draft.edited.instructions = original.instructions
        draft.edited.summary = original.summary
        draft.edited.exampleBefore = original.exampleBefore
        draft.edited.exampleAfter = original.exampleAfter
        draft.edited.freedom = original.allowedFreedom
        draft.edited.isHidden = !original.isShownInPickers
        draft.edited.isForSelections = !original.isForSpeaking
    }

    private func commit(overriding: Bool = false) {
        switch save(draft, overriding) {
        case .saved: close()
        case .conflict: isAsking = true
        case .failed: error = "Your changes are still here. Check available storage and try again."
        }
    }
}
