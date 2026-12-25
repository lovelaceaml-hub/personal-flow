import SwiftUI

/// The open record. The same page is pushed on a phone, sits beside the list on an open Duo and fills
/// the right side of the Mac window.
public struct RecordDetailView: View {
    @Bindable private var model: RecordsModel
    private let page: RecordsModel.Page?
    private let config: CloudConfig

    /// `page` is usually the model's own. A phone passes the last one while it slides away.
    public init(model: RecordsModel, page: RecordsModel.Page?, config: CloudConfig) {
        self.model = model
        self.page = page
        self.config = config
    }

    public var body: some View {
        Group {
            switch page {
            case .ask: MeetingQuestionView(model: model, config: config)
            case .record(.note(let note)): NoteDetail(model: model, note: note).id(note.id)
            case .record(.dictation(let item)): DictationDetail(model: model, item: item).id(item.id)
            case .record(.meeting(let meeting)): MeetingRecordView(model: model, id: meeting.id, config: config).id(meeting.id)
            case nil:
                ContentUnavailableView("Nothing open", systemImage: "tray", description: Text("Choose a record to read it here."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A page that fills the height it has and scrolls when that is not enough, as with large text or the keyboard.
struct RecordPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { content }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 760, minHeight: space.size.height, alignment: .topLeading)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct RecordHeader: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let source: String
    let date: Date
    let copy: (() -> Void)?

    var body: some View {
        // Beside a large button there is no room left for large words.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text("\(source) · \(FlowWords.moment(date))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton("Copy") { copy?() }
                .disabled(copy == nil)
                .fixedSize()
        }
    }
}

private struct OutcomeLine: View {
    let model: RecordsModel
    let id: FlowRecord.ID

    var body: some View {
        if let outcome = model.outcome, outcome.recordID == id {
            Text(outcome.text)
                .font(.footnote)
                .foregroundStyle(outcome.isProblem ? AnyShapeStyle(FlowTheme.attention) : AnyShapeStyle(.secondary))
        }
    }
}

/// Says how many words of distant voices were left out, and gets them back.
private struct LeftOutLine: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: RecordsModel
    let item: HistoryItem?

    var body: some View {
        if let item, item.canRetryWithEveryVoice {
            let isRetrying = model.retryingIDs.contains(item.id)
            let count = item.leftOutWords == 1 ? "1 word of a distant voice left out" : "\(item.leftOutWords) words of distant voices left out"
            // The new text would stay hidden behind an edit.
            let isEdited = model.isEdited(item)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            layout {
                Text(isEdited ? count + ". Reset your edit to get them back." : count)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(isRetrying ? "Retrying…" : "Retry with every voice") { Task { await model.retry(item) } }
                    .recordAction()
                    .disabled(isRetrying || isEdited)
            }
        }
    }
}

private struct VersionPicker: View {
    @Bindable var model: RecordsModel
    let id: FlowRecord.ID
    let current: String

    var body: some View {
        Picker("Version", selection: Binding(
            get: { model.showingOriginal.contains(id) },
            set: { if $0 { model.showingOriginal.insert(id) } else { model.showingOriginal.remove(id) } }
        )) {
            Text(current).tag(false)
            Text("Original").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 280)
    }
}

private extension View {
    func recordAction() -> some View {
        buttonStyle(.bordered).controlSize(.large)
    }
}

private struct PlayButton: View {
    let model: RecordsModel
    let item: HistoryItem

    var body: some View {
        let playing = model.actions?.playingHistoryID == item.id
        Button(playing ? "Stop" : "Play", systemImage: playing ? "stop.fill" : "play.fill") { model.play(item) }
            .recordAction()
    }
}

// MARK: - Dictation

private struct DictationDetail: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var model: RecordsModel
    let item: HistoryItem

    private var id: FlowRecord.ID { .dictation(item.id) }
    private var showsOriginal: Bool { item.hasOriginal && model.showingOriginal.contains(id) }
    private var visibleText: String { showsOriginal ? item.rawText : model.text(of: item) }

    var body: some View {
        RecordPage {
            RecordHeader(source: source, date: item.createdAt, copy: visibleText.isEmpty ? nil : { model.actions?.copyText(visibleText) })
            if let problem = item.problem {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                layout {
                    Text(problem)
                        .font(.subheadline)
                        .foregroundStyle(item.needsAttention ? AnyShapeStyle(FlowTheme.attention) : AnyShapeStyle(.secondary))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if item.canRetry {
                        Button(isRetrying ? "Retrying…" : "Retry") { Task { await model.retry(item) } }
                            .recordAction()
                            .disabled(isRetrying)
                    }
                }
            }
            LeftOutLine(model: model, item: item)
            if item.hasOriginal { VersionPicker(model: model, id: id, current: "Polished") }
            if showsOriginal {
                Text(item.rawText).textSelection(.enabled).flowCard()
                Button("Use this version") {
                    model.edit(item, item.rawText)
                    model.showingOriginal.remove(id)
                }
                .recordAction()
                Spacer(minLength: 0)
            } else if !item.bestText.isEmpty || model.isEdited(item) {
                RecordEditor(model: model, record: id, label: "Dictation text", text: Binding(
                    get: { model.text(of: item) }, set: { model.edit(item, $0) }
                ))
                .frame(minHeight: 160, maxHeight: .infinity)
                if model.isEdited(item) {
                    HStack {
                        Text("Edited here. Save it as a note to keep it.").foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Reset") { model.edit(item, nil) }.buttonStyle(.borderless)
                    }
                    .font(.footnote)
                }
            } else {
                Spacer(minLength: 0)
            }
            OutcomeLine(model: model, id: id)
            if model.teaching?.itemID == item.id { TeachWord(model: model, item: item) } else { actions }
        }
    }

    private var isRetrying: Bool { model.retryingIDs.contains(item.id) }

    private var source: String {
        [item.source.displayLabel, item.appName ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var actions: some View {
        WrapLayout {
            if item.audioRelPath != nil { PlayButton(model: model, item: item) }
            if !model.text(of: item).isEmpty {
                RewriteMenu(model: model, item: item)
                Button("Teach word") { model.startTeaching(item) }.recordAction()
                Button("Save as note") { model.saveAsNote(item) }.recordAction()
            }
            Button("Delete", role: .destructive) { model.delete(.dictation(item)) }.recordAction().foregroundStyle(FlowTheme.failure)
        }
    }
}

private struct RewriteMenu: View {
    @Bindable var model: RecordsModel
    let item: HistoryItem
    @State private var writing = false

    var body: some View {
        Menu {
            RewriteItems(styles: model.rewriteStyles(for: item)) { style in Task { await model.rewrite(item, with: style) } }
            Divider()
            Button("Your own instruction…") { writing = true }
        } label: {
            RewriteLabel(isWorking: model.rewritingID == item.id)
        }
        .rewriteMenu(model)
        .alert("Rewrite", isPresented: $writing) {
            TextField("What should change?", text: $model.instruction)
            Button("Cancel", role: .cancel) {}
            Button("Rewrite") {
                let instruction = model.instruction
                Task { await model.rewrite(item, with: nil, instruction: instruction) }
            }
            .disabled(model.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

/// The styles in a Rewrite menu: those for speaking, then those for finished text.
struct RewriteItems: View {
    let styles: (speaking: [ToneProfile], text: [ToneProfile])
    let pick: (ToneProfile) -> Void

    var body: some View {
        ForEach(styles.speaking) { style in Button(style.name) { pick(style) } }
        if !styles.text.isEmpty {
            Divider()
            ForEach(styles.text) { style in Button(style.name) { pick(style) } }
        }
    }
}

private struct RewriteLabel: View {
    let isWorking: Bool

    var body: some View {
        if isWorking {
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Rewriting") }
        } else {
            Text("Rewrite")
        }
    }
}

private extension View {
    func rewriteMenu(_ model: RecordsModel) -> some View {
        menuStyle(.button).recordAction().fixedSize().disabled(model.rewritingID != nil)
    }
}

/// On the page itself, so the words stay in view and folding the phone keeps what was typed.
private struct TeachWord: View {
    @Bindable var model: RecordsModel
    let item: HistoryItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Which word was wrong?").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(item.teachableWords, id: \.self) { word in
                        Button(word) {
                            model.teaching?.heard = word
                            if model.teaching?.correct.isEmpty == true { model.teaching?.correct = word }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            field("Heard as", \.heard)
            field("Correct spelling", \.correct)
            HStack(spacing: 8) {
                Button("Cancel") { model.teaching = nil }.recordAction()
                Button("Save") { model.saveTeaching() }
                    .flowProminent()
                    .controlSize(.large)
                    .disabled(model.teaching?.canSave != true)
            }
        }
    }

    private func field(_ title: String, _ key: WritableKeyPath<RecordsModel.Teaching, String>) -> some View {
        TextField(title, text: Binding(
            get: { model.teaching?[keyPath: key] ?? "" }, set: { model.teaching?[keyPath: key] = $0 }
        ))
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled()
        #if os(iOS)
        .textInputAutocapitalization(.never)
        #endif
    }
}

// MARK: - Note

private struct NoteDetail: View {
    @Bindable var model: RecordsModel
    let note: QuickNote

    private var id: FlowRecord.ID { .note(note.id) }
    private var draft: NoteDraft { model.draft(of: note) }
    private var showsOriginal: Bool { original != nil && model.showingOriginal.contains(id) }

    /// The words as they were heard, when the note says something else now.
    private var original: String? {
        guard let raw = model.openedRecording?.rawText, !raw.isEmpty, raw != draft.edited.body else { return nil }
        return raw
    }

    var body: some View {
        let copied = showsOriginal ? original ?? "" : draft.edited.body
        RecordPage {
            RecordHeader(source: "Note", date: note.updatedAt, copy: copied.isEmpty ? nil : { model.actions?.copyText(copied) })
            LeftOutLine(model: model, item: model.openedRecording)
            if original != nil { VersionPicker(model: model, id: id, current: "Note") }
            if showsOriginal {
                Text(original ?? "").textSelection(.enabled).flowCard()
                Spacer(minLength: 0)
            } else {
                TitleField(model: model, record: id, title: text(\.title))
                RecordEditor(model: model, record: id, label: "Note text", text: text(\.body))
                    .frame(minHeight: 160, maxHeight: .infinity)
            }
            OutcomeLine(model: model, id: id)
            WrapLayout {
                if let recording = model.openedRecording, recording.audioRelPath != nil { PlayButton(model: model, item: recording) }
                if let recording = model.rewritable(note) {
                    Menu {
                        RewriteItems(styles: (model.rewriteStyles(for: recording).speaking, [])) { style in
                            Task { await model.rewrite(note, with: style) }
                        }
                    } label: {
                        RewriteLabel(isWorking: model.rewritingID == note.id)
                    }
                    .rewriteMenu(model)
                }
                if !draft.isNew {
                    Button(draft.edited.pinned ? "Unpin" : "Pin", systemImage: draft.edited.pinned ? "pin.slash" : "pin") { model.togglePin(note) }
                        .recordAction()
                        .accessibilityHint(draft.edited.pinned ? "Moves this note below pinned notes" : "Keeps this note first under Notes")
                    Button("Delete", role: .destructive) { model.delete(.note(note)) }.recordAction().foregroundStyle(FlowTheme.failure)
                }
            }
        }
        .alert("This note has changed", isPresented: Binding(
            get: { model.conflictedNoteID == note.id }, set: { if !$0 { model.conflictedNoteID = nil } }
        )) {
            Button("Save as Copy") { model.saveAsCopy(note.id) }
            Button("Discard My Edits", role: .destructive) { model.discardDraft(note.id) }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("It was changed or deleted on another device. Save a copy to keep your edits.")
        }
    }

    private func text(_ key: WritableKeyPath<QuickNote, String>) -> Binding<String> {
        Binding(get: { draft.edited[keyPath: key] }, set: { value in
            var next = draft
            guard next.edited[keyPath: key] != value else { return }
            next.edited[keyPath: key] = value
            model.editNote(next)
        })
    }
}

// MARK: - Typing

private struct TitleField: View {
    @Bindable var model: RecordsModel
    let record: FlowRecord.ID
    @Binding var title: String
    #if os(iOS)
    @FocusState private var focused: Bool
    #endif

    var body: some View {
        TextField("Title", text: $title)
            .font(.title3.weight(.semibold))
            .textFieldStyle(.plain)
            #if os(iOS)
            .remembersTyping(model, record: record, field: .title, focused: $focused)
            #endif
    }
}

struct RecordEditor: View {
    @Bindable var model: RecordsModel
    let record: FlowRecord.ID
    let label: String
    @Binding var text: String
    #if os(iOS)
    @FocusState private var focused: Bool
    @State private var caret: TextSelection?
    /// The words as this editor last knew them. Any others came from Reset, a rewrite or another device.
    @State private var known: String?
    #endif

    var body: some View {
        editor
            .font(.body)
            .scrollContentBackground(.hidden)
            .accessibilityLabel(label)
            .flowCard(padding: 6)
    }

    #if os(iOS)
    private var editor: some View {
        TextEditor(
            text: Binding(get: { text }, set: {
                known = $0
                text = $0
            }),
            // While typing, the cursor is ahead of the words for a moment and must be left alone. When the words
            // were replaced from outside, it can stand past the end of shorter ones.
            selection: Binding(get: { (known ?? text) == text ? caret : caret?.fitting(text) }, set: { caret = $0 })
        )
            .remembersTyping(model, record: record, field: .body, focused: $focused)
            .onChange(of: text, initial: true) { _, words in
                if let old = known, old != words { caret = caret?.fitting(words) }
                known = words
            }
            .onAppear {
                guard let saved = model.typing, saved.record == record, saved.field == .body, let range = saved.caret,
                      range.upperBound <= text.count else { return }
                caret = TextSelection(range: text.index(text.startIndex, offsetBy: range.lowerBound)..<text.index(text.startIndex, offsetBy: range.upperBound))
            }
            // While typing, the cursor is ahead of the words for a moment, so look again when they arrive.
            .onChange(of: caret) { rememberCaret() }
            .onChange(of: text) { rememberCaret() }
    }

    private func rememberCaret() {
        guard focused, model.typing?.record == record, case .selection(let range)? = caret?.indices,
              range.fitting(text) == range else { return }
        let start = text.distance(from: text.startIndex, to: range.lowerBound)
        model.typing?.caret = start..<(start + text.distance(from: range.lowerBound, to: range.upperBound))
    }
    #else
    private var editor: some View { TextEditor(text: $text) }
    #endif
}

extension Range<String.Index> {
    /// The same range when it still lies within `text`, or else the end of it.
    func fitting(_ text: String) -> Range<String.Index> {
        // An index from other words can point into the middle of a character here.
        func isPlace(_ index: String.Index) -> Bool {
            let place = String.Index(utf16Offset: index.utf16Offset(in: text), in: text)
            return place == index && place.samePosition(in: text) != nil
        }
        guard upperBound <= text.endIndex, isPlace(lowerBound), isPlace(upperBound) else { return text.endIndex..<text.endIndex }
        return self
    }
}

#if os(iOS)
private extension TextSelection {
    func fitting(_ text: String) -> TextSelection {
        guard case .selection(let range) = indices, range.fitting(text) != range else { return self }
        return TextSelection(range: range.fitting(text))
    }
}

private extension View {
    /// Keeps the keyboard up and the cursor in place when the phone folds and this page is built again.
    func remembersTyping(_ model: RecordsModel, record: FlowRecord.ID, field: RecordsModel.Typing.Field,
                         focused: FocusState<Bool>.Binding) -> some View {
        self.focused(focused)
            .task(id: focused.wrappedValue) {
                if focused.wrappedValue {
                    if model.typing?.record != record || model.typing?.field != field {
                        model.typing = .init(record: record, field: field)
                    }
                } else if model.typing?.record == record, model.typing?.field == field {
                    // Focus also ends when the page is replaced. Then this task is cancelled and the place is kept.
                    do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                    if !focused.wrappedValue { model.typing = nil }
                }
            }
            .task {
                guard model.typing?.record == record, model.typing?.field == field else { return }
                // A page that is still sliding in cannot take the keyboard yet, so ask until it has it, or until
                // the person goes somewhere else.
                for _ in 0..<5 {
                    if focused.wrappedValue { return }
                    if let now = model.typing, now.record != record || now.field != field { return }
                    focused.wrappedValue = true
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                }
            }
    }
}
#endif
