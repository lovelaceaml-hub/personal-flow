import AppKit
import MicrophoneDiagnostics
import PersonalFlowContracts
import PersonalFlowCore
import SwiftUI

@MainActor
final class HubWindowController: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    var onSectionShown: ((HubModel.Section) -> Void)?
    private let model: HubModel

    init(model: HubModel) {
        self.model = model
        super.init()
    }

    func show() {
        model.willShow()
        if let window {
            NSApp.setActivationPolicy(.regular)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.title = "Personal Flow"
        win.titlebarAppearsTransparent = true
        win.minSize = NSSize(width: 820, height: 560)
        win.center()
        win.delegate = self
        win.contentView = NSHostingView(rootView: HubRootView(model: model, onSectionShown: onSectionShown))
        self.window = win

        NSApp.setActivationPolicy(.regular)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        model.didClose()
        NSApp.setActivationPolicy(.accessory)
    }
}

struct HubRootView: View {
    @Bindable var model: HubModel
    let onSectionShown: ((HubModel.Section) -> Void)?

    var body: some View {
        NavigationSplitView {
            List(HubModel.Section.allCases, selection: $model.selectedSection) { section in
                Label(section.rawValue, systemImage: section.icon)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 250)
        } detail: {
            Group {
                switch model.selectedSection {
                case .home: HomeHubView(model: model).onAppear { onSectionShown?(.home) }
                case .history: HistoryHubView(model: model).onAppear { onSectionShown?(.history) }
                case .notes: NotesHubView(model: model).onAppear { onSectionShown?(.notes) }
                case .library: LibraryHubView(model: model).onAppear { onSectionShown?(.library) }
                case .tones: WritingHubView(model: model).onAppear { onSectionShown?(.tones) }
                case .meetings:
                    if model.isPreview, let archive = model.meetingArchive {
                        MeetingLibraryView(archive: archive) {}.onAppear { onSectionShown?(.meetings) }
                    } else if let archive = model.meetingArchive, let capture = model.meetingCapture {
                        MeetingsView(archive: archive, config: model.config, capture: capture, proposedTitle: $model.proposedMeetingTitle).onAppear { onSectionShown?(.meetings) }
                    } else {
                        ContentUnavailableView("Meetings unavailable", systemImage: "person.2.wave.2")
                    }
                case .insights: FlowInsightsView(model: model.insights) { model.selectedSection = .history }.onAppear { onSectionShown?(.insights) }
                case .settings: SettingsHubView(model: model).onAppear { onSectionShown?(.settings) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial)
        }
        .flowTint()
        .safeAreaInset(edge: .bottom) {
            if let banner = model.statusBanner {
                HStack {
                    Image(systemName: "info.circle.fill").foregroundStyle(.tint)
                    Text(banner).font(.callout)
                    Spacer()
                    Button("Dismiss") { model.statusBanner = nil }.buttonStyle(.borderless)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.regularMaterial)
            }
        }
    }
}

// MARK: - Home

private struct HomeHubView: View {
    @Bindable var model: HubModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Personal Flow")
                            .font(.largeTitle.bold())
                        Text("Hold \(model.bindings.dictate.displayName) to dictate · Double-tap to lock · \(model.bindings.commandAndPaste.displayName) for Voice Edit")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        model.onRecordQuickNote?()
                    } label: {
                        Label("Record Quick Note", systemImage: "mic.badge.plus")
                    }
                    .flowProminent()
                }

                if !model.isPreview {
                    UpcomingMeetingRow { title in
                        model.proposedMeetingTitle = title
                        model.selectedSection = .meetings
                    }
                }

                if model.fnEmojiPopupActive && model.bindings.dictate == .fnGlobe {
                    HStack {
                        Image(systemName: "globe")
                            .foregroundStyle(FlowTheme.attention)
                        Text("Tapping Globe opens Emoji & Symbols, which interrupts dictation.")
                        Spacer()
                        Button("Set Globe to Do Nothing") {
                            model.disableMacOSFnEmojiPopup()
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(12)
                    .background(FlowTheme.attention.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }

                if model.wisprRunning {
                    HStack {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.tint)
                        Text("Wispr Flow is also running and may use the same keys.")
                        Spacer()
                        Toggle("Pause Hotkeys", isOn: Binding(
                            get: { model.hotkeysPaused },
                            set: { val in
                                model.hotkeysPaused = val
                                model.onTogglePause?(val)
                            }
                        ))
                        .toggleStyle(.switch)
                    }
                    .padding(12)
                    .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                }

                let recoverable = model.history.filter(\.needsRetry)
                if !recoverable.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Recover recordings", systemImage: "exclamationmark.arrow.trianglehead.counterclockwise.rotate.90")
                            .font(.headline)
                        ForEach(recoverable.prefix(3)) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.rawText.isEmpty ? "Saved recording" : item.rawText)
                                        .lineLimit(2)
                                    Text(item.createdAt, format: .dateTime.month().day().hour().minute())
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                RetryButton(model: model, item: item)
                            }
                        }
                    }
                    .padding(14)
                    .background(FlowTheme.attention.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                }
                HStack {
                    Label(model.hotkeysPaused ? "Hotkeys paused" : "Hotkeys active", systemImage: model.hotkeysPaused ? "pause.circle" : "waveform")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(model.hotkeysPaused ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                    Spacer()
                    Button(model.hotkeysPaused ? "Resume Hotkeys" : "Pause Hotkeys") {
                        model.hotkeysPaused.toggle()
                        model.onTogglePause?(model.hotkeysPaused)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Recent Dictations")
                        .font(.headline)
                    if model.history.isEmpty {
                        ContentUnavailableView("No dictations yet", systemImage: "waveform", description: Text("Hold \(model.bindings.dictate.displayName) anywhere to start dictating."))
                    } else {
                        ForEach(model.history.prefix(6)) { item in
                            let visibleText = item.deliveredText.isEmpty ? item.rawText : item.deliveredText
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: item.source.isMac ? "laptopcomputer" : "iphone")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(visibleText.isEmpty ? "No transcript available" : visibleText)
                                        .lineLimit(2)
                                    HStack(spacing: 8) {
                                        Text(item.source.displayLabel)
                                        if let app = item.appName, !app.isEmpty { Text("· \(app)") }
                                        Text("· \(item.createdAt, style: .relative)")
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(visibleText, forType: .string)
                                    model.statusBanner = "Copied to clipboard."
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .disabled(visibleText.isEmpty)
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Copy dictation")
                            }
                            .padding(.vertical, 8)
                            Divider()
                        }
                    }
                    Button("View History") { model.selectedSection = .history }
                }
                Divider()
                HStack {
                    Text("\(model.stats.totalDictations.formatted()) dictations")
                    Text("·").accessibilityHidden(true)
                    Text("\(model.stats.totalWords.formatted()) words")
                    Spacer()
                    Button("View Insights") { model.selectedSection = .insights }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                if let note = model.notes.first {
                    Divider()
                    HStack {
                        Label(note.title.isEmpty ? "Latest Quick Note" : note.title, systemImage: "note.text")
                            .font(.headline)
                        Spacer()
                        Button("Open Quick Notes") { model.selectedSection = .notes }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - History

private struct RetryButton: View {
    let model: HubModel
    let item: HistoryItem

    var body: some View {
        let retrying = model.retryingIDs.contains(item.id)
        Button(retrying ? "Retrying…" : "Retry") { model.retry(item) }
            .disabled(retrying)
    }
}

private struct HistoryHubView: View {
    @Bindable var model: HubModel
    @State private var query = ""
    @State private var filterSource: String = "all"
    @State private var showRawIDs: Set<String> = []
    @State private var teachTarget: HistoryItem?
    @State private var teachWrong = ""
    @State private var teachCorrect = ""

    @State private var found: [HistoryItem] = []
    @State private var deleteTarget: HistoryItem?

    private var filtered: [HistoryItem] {
        (query.isEmpty ? model.history : found).filter { item in
            switch filterSource {
            case "mac": item.source.isMac
            case "iphone": !item.source.isMac
            default: true
            }
        }
    }

    /// Searches everything that is kept, not only the rows on screen.
    private func search() {
        found = query.isEmpty ? [] : model.coordinator.database.searchHistory(query)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search transcripts or apps…", text: $query)
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: $filterSource) {
                    Text("All").tag("all")
                    Text("Mac").tag("mac")
                    Text("iPhone").tag("iphone")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Device")
                .frame(width: 210)
            }
            .padding()
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { search() }
            }
            .onChange(of: model.history) { search() }

            List(filtered) { item in
                let showingRaw = showRawIDs.contains(item.id)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(item.source.displayLabel, systemImage: item.source.isMac ? "laptopcomputer" : "iphone")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if let app = item.appName, !app.isEmpty {
                            Text(app).font(.caption).foregroundStyle(.secondary)
                        }
                        if item.needsRetry {
                            Text("Needs retry").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(FlowTheme.attention.opacity(0.2), in: Capsule())
                        }
                        Spacer()
                        Text(item.createdAt, format: .dateTime.month().day().hour().minute())
                            .font(.caption2).foregroundStyle(.secondary)
                    }

                    let visibleText = showingRaw || item.deliveredText.isEmpty ? item.rawText : item.deliveredText
                    if !visibleText.isEmpty { Text(visibleText).textSelection(.enabled) }
                    if item.canRetry || visibleText.isEmpty {
                        Text(item.errorMessage ?? "No words were saved.")
                            .font(.callout).foregroundStyle(.secondary)
                    }

                    HStack(spacing: 12) {
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(visibleText, forType: .string)
                        }
                        .disabled(visibleText.isEmpty)
                        if !item.rawText.isEmpty && !item.deliveredText.isEmpty && item.rawText != item.deliveredText {
                            Button(showingRaw ? "Polished" : "Original") {
                                if showingRaw { showRawIDs.remove(item.id) } else { showRawIDs.insert(item.id) }
                            }
                        }
                        if item.audioRelPath != nil {
                            Button {
                                model.toggleAudioPlayback(for: item)
                            } label: {
                                Label(model.playingHistoryID == item.id ? "Stop" : "Play", systemImage: model.playingHistoryID == item.id ? "stop.circle" : "play.circle")
                            }
                        }
                        if item.canRetry { RetryButton(model: model, item: item) }
                        Button("Teach word") {
                            teachWrong = ""
                            teachCorrect = ""
                            teachTarget = item
                        }
                        Spacer()
                        Button(role: .destructive) { deleteTarget = item } label: { Image(systemName: "trash") }
                            .accessibilityLabel("Delete dictation")
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                .padding(.vertical, 6)
            }
        }
        .confirmationDialog("Delete this dictation and its audio?", isPresented: Binding(
            get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }
        ), presenting: deleteTarget) { item in
            Button("Delete", role: .destructive) { model.deleteHistory(item) }
        } message: { _ in Text("It is removed from all your devices.") }
        .sheet(item: $teachTarget) { item in
            VStack(alignment: .leading, spacing: 12) {
                Text("Teach word").font(.headline)
                let candidates = item.teachableWords
                if !candidates.isEmpty {
                    Text("Tap a misheard word:").font(.caption).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(candidates, id: \.self) { word in
                                Button(word) {
                                    teachWrong = word
                                    if teachCorrect.isEmpty { teachCorrect = word }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
                TextField("Heard as (e.g. optimal medicine)", text: $teachWrong).textFieldStyle(.roundedBorder)
                TextField("Correct spelling (e.g. OptimuMedicine)", text: $teachCorrect).textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Cancel") { teachTarget = nil }
                    Button("Save") {
                        model.addVocabulary(wrong: teachWrong, correct: teachCorrect)
                        teachTarget = nil
                    }
                    .flowProminent()
                    .disabled(teachWrong.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || teachCorrect.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 420)
        }
    }
}

// MARK: - Quick Notes

private struct NotesHubView: View {
    @Bindable var model: HubModel
    @State private var selectedNoteID: String?
    @State private var query = ""

    private var visibleNotes: [QuickNote] {
        var notes = model.notes
        if !model.noteDrafts.isEmpty {
            let ids = Set(notes.map(\.id))
            // Keep an edited draft accessible even if another device deleted its source.
            notes.append(contentsOf: model.noteDrafts.values.filter { !ids.contains($0.original.id) }.map(\.original))
        }
        return QuickNote.matching(query, in: notes)
    }

    private func create(_ note: QuickNote) {
        if model.createNote(note) {
            query = ""
            selectedNoteID = note.id
        }
    }

    var body: some View {
        let notes = visibleNotes
        HSplitView {
            VStack {
                HStack {
                    Text("Quick Notes").font(.headline)
                    Spacer()
                    Button {
                        let note = QuickNote(title: "Untitled Note", body: "")
                        create(note)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New note")
                    Button {
                        model.onRecordQuickNote?()
                    } label: {
                        Image(systemName: "mic.fill")
                    }
                    .accessibilityLabel("Record a note")
                }
                .padding(12)

                TextField("Search titles and notes", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 12)
                List(notes, selection: $selectedNoteID) { note in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            if note.pinned {
                                Image(systemName: "pin.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.tint)
                                    .accessibilityLabel("Pinned")
                            }
                            Text(note.title.isEmpty ? "Untitled" : note.title).font(.headline).lineLimit(1)
                        }
                        Text(note.body).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .tag(note.id)
                }
            }
            .frame(minWidth: 220, maxWidth: 280)
            // Stay on the note he is reading when a newer one arrives above it.
            .onAppear { selectedNoteID = selectedNoteID ?? notes.first?.id }

            if let note = notes.first(where: { $0.id == selectedNoteID }) ?? notes.first {
                NoteEditorDetail(model: model, note: note) { copy in
                    guard model.createNote(copy) else { return }
                    model.noteDrafts[note.id] = nil
                    query = ""
                    selectedNoteID = copy.id
                }
                .id(note.id)
            } else if !query.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ContentUnavailableView("No Quick Notes", systemImage: "note.text", description: Text("Dictate when no text field is focused or click + to start a note."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct NoteEditorDetail: View {
    @Bindable var model: HubModel
    let note: QuickNote
    let saveCopy: (QuickNote) -> Void
    @State private var confirmDeletion = false

    private var draft: HubModel.NoteDraft {
        model.noteDrafts[note.id] ?? .init(original: note, edited: note)
    }

    private func text(_ key: WritableKeyPath<QuickNote, String>) -> Binding<String> {
        Binding(get: { draft.edited[keyPath: key] }, set: { value in
            var change = draft
            change.edited[keyPath: key] = value
            model.editNote(change)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Title", text: text(\.title))
                    .font(.title2.bold())
                    .textFieldStyle(.plain)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(draft.edited.body, forType: .string)
                }
                Button(role: .destructive) { confirmDeletion = true } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Delete note")
            }
            TextEditor(text: text(\.body))
                .font(.body)
                .scrollContentBackground(.hidden)
            HStack {
                Group {
                    if model.noteDrafts[note.id] == nil {
                        Text("Saved \(note.updatedAt, format: .dateTime.month().day().hour().minute())")
                    } else {
                        Text("Saving…")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    if model.toggleNotePin(draft.original) == .conflict { model.conflictedNoteID = note.id }
                } label: {
                    Label(draft.edited.pinned ? "Unpin" : "Pin", systemImage: draft.edited.pinned ? "pin.slash" : "pin")
                }
                .accessibilityHint(draft.edited.pinned ? "Moves this note below pinned notes" : "Keeps this note at the top of Quick Notes")
            }
        }
        .padding(20)
        .confirmationDialog("Delete this note?", isPresented: $confirmDeletion) {
            Button("Delete", role: .destructive) {
                model.commitNote(draft, delete: true)
            }
        }
        .alert("This note has changed", isPresented: Binding(
            get: { model.conflictedNoteID == note.id }, set: { if !$0 { model.conflictedNoteID = nil } }
        )) {
            Button("Save as Copy") {
                saveCopy(QuickNote(title: draft.edited.title, body: draft.edited.body, pinned: draft.edited.pinned))
            }
            Button("Discard Draft", role: .destructive) { model.noteDrafts[note.id] = nil }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("The saved note changed or was deleted. Save a separate copy to keep your edits.")
        }
    }
}

// MARK: - Dictionary & Snippets

private struct LibraryHubView: View {
    @Bindable var model: HubModel
    @State private var tab = 0
    @State private var newWrong = ""
    @State private var newCorrect = ""
    @State private var showImport = false
    @State private var csvText = ""
    @State private var importError: String?
    @State private var snippet: SnippetEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("", selection: $tab) {
                    Text("Dictionary (\(model.vocabulary.count))").tag(0)
                    Text("Snippets (\(model.snippets.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 300)
                Spacer()
                if tab == 0 {
                    Button("Import CSV") { showImport = true }
                } else {
                    Button("Add Snippet") { snippet = SnippetEntry(trigger: "", expansion: "") }
                }
            }
            .padding([.top, .horizontal])

            if tab == 0 {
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
                .padding(.horizontal)

                List(model.vocabulary) { entry in
                    HStack {
                        Text(entry.correct).bold()
                        if !entry.wrong.isEmpty {
                            Text("Heard as “\(entry.wrong)”").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) { model.deleteVocabulary(entry) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(entry.correct)")
                    }
                }
            } else {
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
            }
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
        .sheet(isPresented: $showImport) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Import words from CSV").font(.headline)
                Text("Paste one word per line, or `heard as,correct`.").font(.caption).foregroundStyle(.secondary)
                if let importError { Text(importError).foregroundStyle(FlowTheme.failure) }
                TextEditor(text: $csvText).frame(height: 180).border(Color.secondary.opacity(0.3))
                HStack {
                    Spacer()
                    Button("Cancel") { showImport = false }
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
                        model.statusBanner = "Imported \(count) words."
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

// MARK: - Settings & iPhone Provisioning

private struct SettingsHubView: View {
    @Bindable var model: HubModel
    @State private var draft = ConfigDraft()
    @State private var showQRSheet = false
    @State private var showMicrophoneCheck = false
    @State private var showConnections = false

    var body: some View {
        Form {
            Section("Audio") {
                Button { showMicrophoneCheck = true } label: {
                    Label("Microphone check", systemImage: "waveform")
                }
            }

            if model.isPreview {
                Section("Family dictation") {
                    Text("Pair a separate device").foregroundStyle(.secondary)
                }
            } else {
                FamilyCloudPanel(config: model.config)
            }

            Section("Writing") {
                Button("Cleanup, app tones and transforms…") { model.selectedSection = .tones }
            }

            Section("Meetings") {
                Button("Calendar, reminders and sharing with AI apps…") { showConnections = true }
            }

            Section("Provider keys") {
                SecureField("OpenAI (transcription and cleanup)", text: $draft.typed.openAIKey)
                SecureField("Anthropic (cleanup)", text: $draft.typed.anthropicKey)
                SecureField("Groq (faster transcription and cleanup, optional)", text: $draft.typed.groqKey)
                SecureField("Deepgram (live transcription)", text: $draft.typed.deepgramKey)
                Picker("Claude model for cleanup", selection: Binding(
                    get: { model.config.anthropicPolishModel },
                    set: { value in model.updateConfig { $0.anthropicPolishModel = value } }
                )) {
                    Text("Claude Haiku 5.5 (default)").tag("claude-haiku-5-5")
                    Text("Claude Haiku 4.5").tag("claude-haiku-4-5")
                }
                HStack {
                    Button("Save Keys") {
                        save(ConfigDraft.apiKeys, message: "Keys saved.")
                    }
                    .flowProminent()
                    Spacer()
                    Text(providerSummary(for: model.config))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Live transcription", isOn: Binding(
                    get: { model.config.realtimeStreamingEnabled },
                    set: { value in model.updateConfig { $0.realtimeStreamingEnabled = value } }
                ))
                Toggle("Use Groq first when its key is saved", isOn: Binding(
                    get: { model.config.groqTurboEnabled },
                    set: { value in model.updateConfig { $0.groqTurboEnabled = value } }
                ))
            }

            Section("Sync and iPhone setup") {
                SecureField("GitHub token (needs the gist permission)", text: $draft.typed.githubToken)
                TextField("Private gist ID", text: $draft.typed.gistID)
                HStack {
                    Button("Save & Sync Now") {
                        guard save(ConfigDraft.sync) else { return }
                        if model.config.gistAESKeyBase64.isEmpty {
                            guard model.updateConfig({ $0.gistAESKeyBase64 = EncryptedGistSync.generateAESKeyBase64() }) else { return }
                        }
                        Task { await model.syncNow() }
                    }
                    .disabled(draft.typed.gistID.isEmpty || draft.typed.githubToken.isEmpty || model.isSyncing)
                    if draft.typed.gistID.isEmpty && !draft.typed.githubToken.isEmpty {
                        Button("Create Private Gist") {
                            guard save([\.githubToken]) else { return }
                            Task { await model.createSecretGistIfNeeded() }
                        }
                        .disabled(model.isSyncing)
                    }
                    Spacer()
                    Button {
                        showQRSheet = true
                    } label: {
                        Label("Show Setup Code", systemImage: "qrcode")
                    }
                    .disabled(!model.config.hasASRKey)
                }
                if let err = model.syncError {
                    Text(err).font(.caption).foregroundStyle(FlowTheme.failure)
                } else {
                    Text("Last synced: \(FlowWords.syncAge(model.lastSyncAt))").font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("iPhone app renewal") {
                HStack {
                    if let exp = model.iphoneProfileExpiresAt {
                        Text("The iPhone app runs until \(exp.formatted(date: .abbreviated, time: .shortened))")
                    } else {
                        Text("No iPhone install recorded yet.")
                    }
                    Spacer()
                    Button(model.isResigning ? "Renewing…" : "Renew Now") {
                        Task { await model.triggerIPhoneResign() }
                    }
                    .disabled(model.isResigning)
                }
                if let result = model.resignResult { Text(result).font(.callout) }
                if !model.resignOutput.isEmpty {
                    DisclosureGroup("Details") {
                        Text(model.resignOutput)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }

            Section("Keys, sounds and privacy") {
                Picker("Dictation key", selection: Binding(
                    get: { model.bindings.dictate },
                    set: { var b = model.bindings; b.dictate = $0; model.saveBindings(b) }
                )) {
                    keyChoices([.fnGlobe, .rightCommand, .rightOption, .rightControl, .mouseButton(3)],
                               current: model.bindings.dictate, taken: model.bindings.commandAndPaste)
                }

                Picker("Voice edit and paste last key", selection: Binding(
                    get: { model.bindings.commandAndPaste },
                    set: { var b = model.bindings; b.commandAndPaste = $0; model.saveBindings(b) }
                )) {
                    keyChoices([.rightOption, .rightControl, .rightCommand],
                               current: model.bindings.commandAndPaste, taken: model.bindings.dictate)
                }
                if model.bindings.dictate == model.bindings.commandAndPaste {
                    Text("Both actions use the same key. Choose a different key for one of them.")
                        .font(.caption).foregroundStyle(FlowTheme.attention)
                }

                Toggle("Use the text around the cursor to improve accuracy", isOn: Binding(
                    get: { model.contextAwarenessEnabled },
                    set: { model.setContextAwareness($0) }
                ))
                Toggle("Sounds for start, stop and paste", isOn: Binding(
                    get: { model.soundCuesEnabled },
                    set: { model.setSoundCues($0) }
                ))
                Toggle("Open at login", isOn: Binding(
                    get: { model.launchAtLoginEnabled },
                    set: { model.setLaunchAtLogin($0) }
                ))
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.config, initial: true) { draft.follow($1) }
        .sheet(isPresented: $showConnections) {
            VStack(spacing: 0) {
                MeetingConnectionsView(archive: model.meetingArchive)
                HStack {
                    Spacer()
                    Button("Done") { showConnections = false }.keyboardShortcut(.cancelAction)
                }
                .padding(16)
            }
            .frame(width: 560, height: 520)
        }
        .sheet(isPresented: $showMicrophoneCheck) {
            VStack(alignment: .trailing) {
                MicrophoneCheckView(begin: model.beginMicrophoneCheck, end: model.endMicrophoneCheck)
                Button("Done") { showMicrophoneCheck = false }
                    .keyboardShortcut(.cancelAction)
                    .padding([.bottom, .trailing], 16)
            }
            .frame(width: 420)
        }
        .sheet(isPresented: $showQRSheet) {
            VStack(spacing: 14) {
                Text("Scan in Personal Flow on iPhone")
                    .font(.headline)
                Text("On your iPhone, open Settings > Set Up from Mac. This code holds your keys, so show it only to your own phone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if let img = model.generateQRCodeImage() {
                    Image(nsImage: img)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 240, height: 240)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    Text("The setup code could not be made. Check that your keys are saved.")
                }
                Button("Done") { showQRSheet = false }
                    .flowProminent()
            }
            .padding(24)
            .frame(width: 360)
        }
    }

    @discardableResult
    private func save(_ fields: [ConfigDraft.Field], message: String? = nil) -> Bool {
        model.updateConfig(saved: message) { draft.apply(fields, to: &$0) }
    }

    /// Leaves out the key the other action already uses.
    private func keyChoices(_ keys: [TriggerBinding], current: TriggerBinding, taken: TriggerBinding) -> some View {
        ForEach(keys.filter { $0 != taken || $0 == current }, id: \.self) { Text($0.displayName).tag($0) }
    }

    private func providerSummary(for config: CloudConfig) -> String {
        let asr = config.hasDeepgramKey ? "Deepgram" : (config.hasASRKey ? "OpenAI" : "None")
        let polish: String
        if config.hasGroqKey && config.groqTurboEnabled {
            polish = "Groq"
        } else if config.hasAnthropicKey {
            polish = "Claude"
        } else if config.hasASRKey {
            polish = "OpenAI"
        } else {
            polish = "None"
        }
        return "Transcription: \(asr) · Cleanup: \(polish)"
    }
}
