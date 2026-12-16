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
                case .tones: TonesHubView(model: model).onAppear { onSectionShown?(.tones) }
                case .settings: SettingsHubView(model: model).onAppear { onSectionShown?(.settings) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.ultraThinMaterial)
        }
        .safeAreaInset(edge: .bottom) {
            if let banner = model.statusBanner {
                HStack {
                    Image(systemName: "info.circle.fill").foregroundStyle(.blue)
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
                    .buttonStyle(.borderedProminent)
                }

                if model.fnEmojiPopupActive && model.bindings.dictate == .fnGlobe {
                    HStack {
                        Image(systemName: "globe")
                            .foregroundStyle(.orange)
                        Text("macOS Globe key currently opens Emoji & Symbols when tapped.")
                        Spacer()
                        Button("Set Globe to Do Nothing") {
                            model.disableMacOSFnEmojiPopup()
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(12)
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }

                if model.wisprRunning {
                    HStack {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.blue)
                        Text("Wispr Flow is also running. You can pause Personal Flow hotkeys anytime from the menu bar.")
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
                    .background(.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                    StatCard(title: "Words Dictated", value: "\(model.stats.totalWords)", icon: "text.word.spacing", color: .blue)
                    StatCard(title: "Average Speed", value: "\(model.stats.averageWPM) WPM", icon: "bolt.fill", color: .purple)
                    StatCard(title: "Time Saved", value: "\(model.stats.estimatedMinutesSaved) min", icon: "clock.fill", color: .green)
                    StatCard(title: "Daily Streak", value: "\(model.stats.streakDays)d", icon: "flame.fill", color: .orange)
                }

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
                            }
                            .padding(10)
                            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
            .padding(24)
        }
    }
}

private struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(color)
            Text(value)
                .font(.title2.bold().monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - History

private struct HistoryHubView: View {
    @Bindable var model: HubModel
    @State private var query = ""
    @State private var filterSource: String = "all"
    @State private var showRawIDs: Set<String> = []
    @State private var teachTarget: HistoryItem?
    @State private var teachWrong = ""
    @State private var teachCorrect = ""

    var filtered: [HistoryItem] {
        model.history.filter { item in
            if filterSource == "mac" && !item.source.isMac { return false }
            if filterSource == "iphone" && item.source.isMac { return false }
            if query.isEmpty { return true }
            return item.deliveredText.localizedCaseInsensitiveContains(query)
                || item.rawText.localizedCaseInsensitiveContains(query)
                || (item.appName ?? "").localizedCaseInsensitiveContains(query)
        }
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
                .frame(width: 210)
            }
            .padding()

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
                        if item.state == .failedRetryable {
                            Text("Needs Retry").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(.orange.opacity(0.2), in: Capsule())
                        }
                        Spacer()
                        Text(item.createdAt, format: .dateTime.month().day().hour().minute())
                            .font(.caption2).foregroundStyle(.secondary)
                    }

                    let visibleText = showingRaw || item.deliveredText.isEmpty ? item.rawText : item.deliveredText
                    Text(visibleText)
                        .textSelection(.enabled)

                    HStack(spacing: 12) {
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(visibleText, forType: .string)
                        }
                        .disabled(visibleText.isEmpty)
                        if !item.rawText.isEmpty && !item.deliveredText.isEmpty && item.rawText != item.deliveredText {
                            Button(showingRaw ? "Show Polished" : "Show Raw") {
                                if showingRaw { showRawIDs.remove(item.id) } else { showRawIDs.insert(item.id) }
                            }
                        }
                        if item.audioRelPath != nil {
                            Button {
                                model.toggleAudioPlayback(for: item)
                            } label: {
                                Label(model.playingHistoryID == item.id ? "Stop" : "Play Audio", systemImage: model.playingHistoryID == item.id ? "stop.circle" : "play.circle")
                            }
                        }
                        if item.state == .failedRetryable && item.audioRelPath != nil {
                            Button("Retry") {
                                Task {
                                    do {
                                        _ = try await model.coordinator.retryFailedItem(id: item.id)
                                        model.statusBanner = "Recovered recording saved in History."
                                    } catch {
                                        model.statusBanner = error.localizedDescription
                                    }
                                    model.reloadHistory()
                                }
                            }
                        }
                        Button("+ Dictionary") {
                            teachWrong = ""
                            teachCorrect = ""
                            teachTarget = item
                        }
                        Spacer()
                        Button(role: .destructive) {
                            do {
                                try model.coordinator.database.softDeleteHistory(id: item.id)
                                model.reloadHistory()
                                model.coordinator.triggerBackgroundSync()
                            } catch {
                                model.statusBanner = "Could not delete recording. \(error.localizedDescription)"
                            }
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                .padding(.vertical, 6)
            }
        }
        .sheet(item: $teachTarget) { item in
            VStack(alignment: .leading, spacing: 12) {
                Text("Teach Personal Dictionary").font(.headline)
                let candidates = Self.candidateWords(from: item)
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
                    .buttonStyle(.borderedProminent)
                    .disabled(teachWrong.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || teachCorrect.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 420)
        }
    }

    private static func candidateWords(from item: HistoryItem) -> [String] {
        let combined = "\(item.rawText) \(item.deliveredText)"
        var seen: Set<String> = []
        var result: [String] = []
        let trimChars = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)
        for token in combined.split(whereSeparator: { $0.isWhitespace }) {
            let cleaned = String(token).trimmingCharacters(in: trimChars)
            if cleaned.count >= 2 && seen.insert(cleaned.lowercased()).inserted {
                result.append(cleaned)
                if result.count >= 20 { break }
            }
        }
        return result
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
                    Button {
                        model.onRecordQuickNote?()
                    } label: {
                        Image(systemName: "mic.fill")
                    }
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
    @State private var conflict = false
    @State private var confirmDeletion = false

    private var draft: HubModel.NoteDraft {
        model.noteDrafts[note.id] ?? .init(original: note, edited: note)
    }

    private func text(_ key: WritableKeyPath<QuickNote, String>) -> Binding<String> {
        Binding(get: { draft.edited[keyPath: key] }, set: { value in
            var change = draft
            change.edited[keyPath: key] = value
            model.noteDrafts[note.id] = change.edited == change.original ? nil : change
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
                Text("Updated \(note.updatedAt, style: .relative)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    conflict = model.toggleNotePin(draft.original) == .conflict
                } label: {
                    Label(draft.edited.pinned ? "Unpin" : "Pin", systemImage: draft.edited.pinned ? "pin.slash" : "pin")
                }
                .accessibilityHint(draft.edited.pinned ? "Moves this note below pinned notes" : "Keeps this note at the top of Quick Notes")
                Button("Save Changes") {
                    conflict = model.commitNote(draft) == .conflict
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.noteDrafts[note.id] == nil)
                .keyboardShortcut("s", modifiers: .command)
            }
        }
        .padding(20)
        .confirmationDialog("Delete this note and its draft?", isPresented: $confirmDeletion) {
            Button("Delete", role: .destructive) {
                conflict = model.commitNote(draft, delete: true) == .conflict
            }
        }
        .alert("This note has changed", isPresented: $conflict) {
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
    @State private var newTrigger = ""
    @State private var newExpansion = ""
    @State private var showImport = false
    @State private var csvText = ""
    @State private var importError: String?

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
                }
            }
            .padding([.top, .horizontal])

            if tab == 0 {
                HStack {
                    TextField("Word or phrase", text: $newCorrect).textFieldStyle(.roundedBorder)
                    TextField("Misheard as (optional)", text: $newWrong).textFieldStyle(.roundedBorder)
                    Button("Add") {
                        if model.addVocabulary(wrong: newWrong, correct: newCorrect) {
                            newWrong = ""
                            newCorrect = ""
                        }
                    }
                    .buttonStyle(.borderedProminent)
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
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Spoken trigger (e.g. insert my signature)", text: $newTrigger).textFieldStyle(.roundedBorder)
                    HStack {
                        TextField("Exact expansion text…", text: $newExpansion).textFieldStyle(.roundedBorder)
                        Button("Add Snippet") {
                            if model.addSnippet(trigger: newTrigger, expansion: newExpansion) {
                                newTrigger = ""
                                newExpansion = ""
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.horizontal)

                List(model.snippets) { entry in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(entry.trigger).font(.headline)
                            Text(entry.expansion).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) { model.deleteSnippet(entry) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .sheet(isPresented: $showImport) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Import Wispr / Custom Dictionary CSV").font(.headline)
                Text("Paste lines as `wrong,correct` or one term per line.").font(.caption).foregroundStyle(.secondary)
                if let importError { Text(importError).foregroundStyle(.red) }
                TextEditor(text: $csvText).frame(height: 180).border(Color.secondary.opacity(0.3))
                HStack {
                    Spacer()
                    Button("Cancel") { showImport = false }
                    Button("Import") {
                        guard let count = model.importVocabularyCSV(csvText) else {
                            importError = "Couldn’t save the dictionary. Your text is still here."
                            return
                        }
                        guard count > 0 else {
                            importError = "Paste at least one term to import."
                            return
                        }
                        importError = nil
                        model.statusBanner = "Imported \(count) dictionary terms."
                        csvText = ""
                        showImport = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            .frame(width: 440)
        }
    }
}

// MARK: - Tones & Transforms

private struct TonesHubView: View {
    @Bindable var model: HubModel
    @State private var newBundleID = ""
    @State private var newAppName = ""
    @State private var newToneID = "work"
    @State private var newTransformName = ""
    @State private var newTransformInstruction = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Per-App Automatic Tones").font(.headline)
                HStack {
                    TextField("App Name (e.g. Mail)", text: $newAppName).textFieldStyle(.roundedBorder)
                    TextField("Bundle ID (e.g. com.apple.mail)", text: $newBundleID).textFieldStyle(.roundedBorder)
                    Picker("Tone", selection: $newToneID) {
                        ForEach(model.tones) { t in Text(t.name).tag(t.id) }
                    }
                    .frame(width: 140)
                    Button("Add") {
                        model.saveAppMapping(bundleID: newBundleID, appName: newAppName, toneID: newToneID)
                        newBundleID = ""; newAppName = ""
                    }
                    .buttonStyle(.borderedProminent)
                }

                ForEach(model.appMappings) { m in
                    HStack {
                        Text(m.appName).bold()
                        Text(m.bundleID).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(model.tones.first(where: { $0.id == m.toneID })?.name ?? m.toneID)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.quaternary, in: Capsule())
                    }
                    .padding(8)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                }

                Divider()
                Text("Saved Transforms (Voice Edit)").font(.headline)
                HStack {
                    TextField("Transform Name", text: $newTransformName).textFieldStyle(.roundedBorder)
                    TextField("Instruction prompt…", text: $newTransformInstruction).textFieldStyle(.roundedBorder)
                    Button("Add") {
                        guard !newTransformName.isEmpty, !newTransformInstruction.isEmpty else { return }
                        model.saveTransform(TransformSpec(name: newTransformName, instruction: newTransformInstruction))
                        newTransformName = ""; newTransformInstruction = ""
                    }
                    .buttonStyle(.borderedProminent)
                }

                ForEach(model.transforms) { spec in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(spec.name).bold()
                            if spec.isExpanding {
                                Text("Expanding").font(.caption2).padding(.horizontal, 6).padding(.vertical, 2).background(.purple.opacity(0.2), in: Capsule())
                            }
                            Spacer()
                        }
                        Text(spec.instruction).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(24)
        }
    }
}

// MARK: - Settings & iPhone Provisioning

private struct SettingsHubView: View {
    @Bindable var model: HubModel
    @State private var openAIKey = ""
    @State private var anthropicKey = ""
    @State private var groqKey = ""
    @State private var deepgramKey = ""
    @State private var githubToken = ""
    @State private var gistID = ""
    @State private var showQRSheet = false
    @State private var showMicrophoneCheck = false

    var body: some View {
        Form {
            Section("Audio") {
                Button { showMicrophoneCheck = true } label: {
                    Label("Microphone check", systemImage: "waveform")
                }
            }

            FamilyCloudPanel(config: model.config)

            Section("Cloud AI Keys (Keychain)") {
                SecureField("OpenAI API Key (gpt-4o-transcribe / gpt-6-luna)", text: $openAIKey)
                SecureField("Anthropic API Key (Claude Haiku 5.5 / Sonnet 5.5)", text: $anthropicKey)
                SecureField("Groq API Key (Optional Turbo ASR & Polish)", text: $groqKey)
                SecureField("Deepgram API Key (Nova-3 Sub-300ms Live STT)", text: $deepgramKey)
                Picker("Anthropic Polish Model", selection: Binding(
                    get: { model.config.anthropicPolishModel },
                    set: {
                        var next = model.config
                        next.anthropicPolishModel = $0
                        model.saveConfig(next)
                    }
                )) {
                    Text("Claude Haiku 5.5 (Default)").tag("claude-haiku-5-5")
                    Text("Claude Haiku 4.5").tag("claude-haiku-4-5")
                }
                HStack {
                    Button("Save API Keys") {
                        var next = model.config
                        next.openAIKey = openAIKey
                        next.anthropicKey = anthropicKey
                        next.groqKey = groqKey
                        next.deepgramKey = deepgramKey
                        model.saveConfig(next)
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                    Text(providerSummary(for: model.config))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Live Realtime Streaming (Sub-Second Paste)", isOn: Binding(
                    get: { model.config.realtimeStreamingEnabled },
                    set: {
                        var next = model.config
                        next.realtimeStreamingEnabled = $0
                        model.saveConfig(next)
                    }
                ))
                Toggle("Groq Turbo (when Groq key is set)", isOn: Binding(
                    get: { model.config.groqTurboEnabled },
                    set: {
                        var next = model.config
                        next.groqTurboEnabled = $0
                        model.saveConfig(next)
                    }
                ))
            }

            Section("Encrypted GitHub Gist Sync & iPhone QR Setup") {
                SecureField("GitHub Token (gist scope)", text: $githubToken)
                TextField("Secret Gist ID", text: $gistID)
                HStack {
                    Button("Save & Sync Now") {
                        var next = model.config
                        next.githubToken = githubToken
                        next.gistID = gistID
                        if next.gistAESKeyBase64.isEmpty {
                            next.gistAESKeyBase64 = EncryptedGistSync.generateAESKeyBase64()
                        }
                        model.saveConfig(next)
                        Task { await model.syncNow() }
                    }
                    if gistID.isEmpty && !githubToken.isEmpty {
                        Button("Create Secret Gist") {
                            var next = model.config
                            next.githubToken = githubToken
                            model.saveConfig(next)
                            Task { await model.createSecretGistIfNeeded() }
                        }
                    }
                    Spacer()
                    Button {
                        showQRSheet = true
                    } label: {
                        Label("Show iPhone Setup QR", systemImage: "qrcode")
                    }
                    .disabled(!model.config.hasASRKey)
                }
                if let err = model.syncError {
                    Text(err).font(.caption).foregroundStyle(.red)
                } else {
                    Text("Last synced: \(model.lastSyncAt)").font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("iPhone 7-Day Free Signing") {
                HStack {
                    if let exp = model.iphoneProfileExpiresAt {
                        Text("Profile expires \(exp, style: .relative) (\(exp.formatted(date: .abbreviated, time: .shortened)))")
                    } else {
                        Text("No iPhone install recorded yet.")
                    }
                    Spacer()
                    Button(model.isResigning ? "Refreshing…" : "Refresh iPhone Now") {
                        Task { await model.triggerIPhoneResign() }
                    }
                    .disabled(model.isResigning)
                }
                if !model.resignOutput.isEmpty {
                    Text(model.resignOutput)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(6)
                }
            }

            Section("Hotkeys & Privacy") {
                Picker("Dictation Key", selection: Binding(
                    get: { model.bindings.dictate },
                    set: { var b = model.bindings; b.dictate = $0; model.saveBindings(b) }
                )) {
                    Text("Fn / Globe").tag(TriggerBinding.fnGlobe)
                    Text("Right Command (⌘)").tag(TriggerBinding.rightCommand)
                    Text("Right Option (⌥)").tag(TriggerBinding.rightOption)
                    Text("Right Control (⌃)").tag(TriggerBinding.rightControl)
                    Text("Mouse Button 4").tag(TriggerBinding.mouseButton(3))
                }

                Picker("Voice Edit & Paste-Last Key", selection: Binding(
                    get: { model.bindings.commandAndPaste },
                    set: { var b = model.bindings; b.commandAndPaste = $0; model.saveBindings(b) }
                )) {
                    Text("Right Option (⌥)").tag(TriggerBinding.rightOption)
                    Text("Right Control (⌃)").tag(TriggerBinding.rightControl)
                    Text("Right Command (⌘)").tag(TriggerBinding.rightCommand)
                }

                Toggle("Context Awareness (Accessibility)", isOn: Binding(
                    get: { model.contextAwarenessEnabled },
                    set: { model.setContextAwareness($0) }
                ))
                Toggle("Sound Cues (Start / Stop / Paste)", isOn: Binding(
                    get: { model.coordinator.database.getSettingBool("sound_cues_enabled", default: true) },
                    set: {
                        try? model.coordinator.database.setSettings(["sound_cues_enabled": $0 ? "1" : "0"])
                    }
                ))
                Toggle("Launch at Login", isOn: Binding(
                    get: { model.launchAtLoginEnabled },
                    set: { enabled in
                        _ = LoginItem.setEnabled(enabled)
                        model.launchAtLoginEnabled = LoginItem.isEnabled
                    }
                ))
            }
        }
        .formStyle(.grouped)
        .onAppear {
            openAIKey = model.config.openAIKey
            anthropicKey = model.config.anthropicKey
            groqKey = model.config.groqKey
            deepgramKey = model.config.deepgramKey
            githubToken = model.config.githubToken
            gistID = model.config.gistID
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
                Text("Open Personal Flow → Settings → Scan Mac Setup QR Code. Transfers your encrypted sync key and API keys directly over camera.")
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
                    Text("Could not generate QR code.")
                }
                Button("Done") { showQRSheet = false }
                    .buttonStyle(.borderedProminent)
            }
            .padding(24)
            .frame(width: 360)
        }
    }

    private func providerSummary(for config: CloudConfig) -> String {
        let asr = config.hasDeepgramKey ? "Deepgram Nova-3" : (config.hasASRKey ? "OpenAI" : "None")
        let polish: String
        if config.hasGroqKey && config.groqTurboEnabled {
            polish = "Groq Turbo"
        } else if config.hasAnthropicKey {
            polish = "Claude"
        } else if config.hasASRKey {
            polish = "OpenAI"
        } else {
            polish = "None"
        }
        return "ASR: \(asr) · Polish: \(polish)"
    }
}
