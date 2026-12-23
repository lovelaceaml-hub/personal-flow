#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

public struct PersonalFlowView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var host: SessionHost

    public init(host: SessionHost) {
        self.host = host
    }

    public var body: some View {
        TabView(selection: $host.selectedTab) {
            HomeIOSTab(host: host)
                .tabItem { Label("Home", systemImage: "waveform.circle.fill") }
                .tag(AppTab.home)

            NotesIOSTab(host: host)
                .tabItem { Label("Notes", systemImage: "note.text") }
                .tag(AppTab.notes)

            HistoryIOSTab(host: host)
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(AppTab.history)

            LibraryIOSTab(host: host)
                .tabItem { Label("Library", systemImage: "character.book.closed.fill") }
                .tag(AppTab.library)

            SettingsIOSTab(host: host)
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppTab.settings)
        }
        // SessionHost already loaded the initial state. Refresh on later returns to the app.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { host.becameActive() }
        }
    }
}

// MARK: - Recording controls

/// The running note, with Cancel and Done.
private struct RecordingControls: View {
    @Bindable var host: SessionHost

    var body: some View {
        HStack(spacing: 10) {
            if host.activity == .recording {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text("Recording Quick Note…")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(String(format: "%d:%02d", Int(host.recordedSeconds) / 60, Int(host.recordedSeconds) % 60))
                    .font(.subheadline.monospacedDigit())
                Button(role: .cancel) { host.cancelQuickNote() } label: {
                    Image(systemName: "xmark.circle")
                }
                .accessibilityLabel("Cancel recording")
                .buttonStyle(.borderless)
                Button("Done") { host.finishQuickNote() }
                    .buttonStyle(.borderedProminent)
            } else {
                ProgressView()
                Text("Transcribing & Polishing…")
                    .font(.subheadline)
            }
        }
    }
}

private extension View {
    /// Keeps Cancel and Done in reach on pages that cover Home.
    func recordingBar(_ host: SessionHost) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if host.activity != .idle {
                RecordingControls(host: host)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.bar)
            }
        }
    }
}

// MARK: - Home

private struct HomeIOSTab: View {
    @Bindable var host: SessionHost
    @State private var editTarget: HistoryItem?

    var body: some View {
        NavigationStack {
            List {
                if let exp = host.profileExpiresAt {
                    let hoursLeft = exp.timeIntervalSinceNow / 3600
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: hoursLeft < 48 ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                                .foregroundStyle(hoursLeft < 48 ? .orange : .green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hoursLeft < 48 ? "iPhone Profile Expiring Soon" : "Free Signing Active")
                                    .font(.subheadline.weight(.semibold))
                                Text("Refreshes automatically when near your Mac on Wi-Fi · Expires \(exp, style: .relative)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    VStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Dictation")
                                .font(.headline)
                            Text(host.keysUnavailable
                                 ? "Your saved keys can’t be read right now. Reopen Personal Flow and try again."
                                 : host.config.hasAnyTranscriptionKey
                                    ? "Switch to the Personal Flow keyboard and tap Dictate."
                                    : "Open Settings to connect a transcription provider.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if host.activity == .idle {
                            Button {
                                Task { await host.startQuickNote() }
                            } label: {
                                Label("Quick Note", systemImage: "mic.badge.plus")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            RecordingControls(host: host)
                                .padding(.vertical, 4)
                        }
                    }
                    .padding(.vertical, 6)
                }

                if let syncError = host.syncError {
                    Section {
                        Text("Sync: \(syncError)").font(.callout).foregroundStyle(.red)
                    }
                }
                if let msg = host.statusMessage {
                    Section {
                        Text(msg).font(.callout).foregroundStyle(.blue)
                    }
                }
                if let err = host.lastError {
                    Section {
                        Text(err).font(.callout).foregroundStyle(.red)
                    }
                }

                if !host.recoveryItems.isEmpty {
                    Section("Recording recovery") {
                        ForEach(host.recoveryItems) { item in
                            Button { editTarget = item } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.rawText.isEmpty ? "Saved recording" : String(item.rawText.prefix(80)))
                                    if let problem = PhoneHistoryPresentation.problem(item) {
                                        Text(problem).font(.caption).foregroundStyle(.orange)
                                    }
                                    Text(item.createdAt, style: .relative)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .tint(.primary)
                        }
                    }
                }

                Section {
                    NavigationLink {
                        PhoneMeetingsView(host: host).recordingBar(host)
                    } label: {
                        Label("Meetings", systemImage: "waveform")
                    }
                    NavigationLink {
                        FlowInsightsView(database: host.database).recordingBar(host)
                    } label: {
                        Label("Writing insights", systemImage: "chart.bar.xaxis")
                    }
                }

                Section("Your Stats") {
                    HStack {
                        StatTile(label: "Words", value: "\(host.stats.totalWords)")
                        StatTile(label: "Speed", value: "\(host.stats.averageWPM) WPM")
                        StatTile(label: "Saved", value: "\(host.stats.estimatedMinutesSaved)m")
                        StatTile(label: "Streak", value: "\(host.stats.streakDays)d")
                    }
                }

                Section("Setup Checklist") {
                    StatusRow(title: "Cloud Keys Provisioned", ok: host.config.hasASRKey)
                    StatusRow(title: "Encrypted Gist Sync", ok: host.config.hasSyncConfig)
                    StatusRow(title: "Microphone Access", ok: host.microphone == .granted)
                    StatusRow(title: "Shared App Group", ok: host.appGroup.isUsable)
                }
            }
            .navigationTitle("Personal Flow")
            .refreshable { await host.syncNow() }
            .sheet(item: $editTarget) { item in
                NavigationStack { HistoryEditor(host: host, item: item) }
            }
        }
    }
}

private struct PhoneMeetingsView: View {
    @Bindable var host: SessionHost
    @State private var archive = MeetingArchive.local()
    @State private var recording = false
    @State private var revision = 0

    var body: some View {
        MeetingLibraryView(archive: archive, config: host.config, revision: revision, beforeDelete: { id in
            guard MeetingCapturePanel.canDeleteMeeting(id) else { throw CocoaError(.userCancelled) }
        }) {
            guard host.activity == .idle else { return }
            recording = true
        }
        .padding()
        .navigationTitle("Meetings")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $recording, onDismiss: { revision += 1 }) {
            MeetingCapturePanel(host: host, archive: archive) { revision += 1 }
        }
    }
}

private struct StatTile: View {
    let label: String
    let value: String
    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(.headline.monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct StatusRow: View {
    let title: String
    let ok: Bool
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(ok ? .green : .orange)
        }
    }
}

// MARK: - Notes

private struct NotesIOSTab: View {
    @Bindable var host: SessionHost
    @State private var query = ""
    @State private var editTarget: QuickNote?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                let matches = QuickNote.matching(query, in: host.notes)
                if host.notes.isEmpty {
                    ContentUnavailableView("No Quick Notes", systemImage: "note.text", description: Text("Tap Quick Note on Home or Action Button to capture a voice note."))
                } else if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ForEach(matches) { note in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                if note.pinned {
                                    Image(systemName: "pin.fill")
                                        .font(.caption)
                                        .foregroundStyle(.tint)
                                        .accessibilityLabel("Pinned")
                                }
                                Text(note.title.isEmpty ? "Voice Note" : note.title)
                                    .font(.headline)
                            }
                            Text(note.body)
                                .font(.body)
                                .foregroundStyle(.secondary)
                            HStack {
                                Text(note.updatedAt, style: .relative)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                Button {
                                    UIPasteboard.general.string = note.body
                                } label: {
                                    Text("Copy").frame(minWidth: 44, minHeight: 44)
                                }
                                .font(.subheadline)
                                Button { editTarget = note } label: {
                                    Text("Edit").frame(minWidth: 44, minHeight: 44)
                                }
                                .font(.subheadline)
                                Button {
                                    problem = host.toggleNotePin(note)
                                } label: {
                                    Label(note.pinned ? "Unpin" : "Pin", systemImage: note.pinned ? "pin.slash" : "pin")
                                        .frame(minWidth: 44, minHeight: 44)
                                }
                                .font(.subheadline)
                                .accessibilityHint(note.pinned ? "Moves this note below pinned notes" : "Keeps this note at the top of Quick Notes")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Quick Notes")
            .searchable(text: $query, prompt: "Search titles and notes")
            .problemAlert($problem)
            .sheet(item: $editTarget) { note in
                NavigationStack { NoteEditor(host: host, note: note) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await host.startQuickNote() }
                    } label: {
                        Image(systemName: "mic.badge.plus")
                    }
                    .accessibilityLabel("Record Quick Note")
                }
            }
            .refreshable { await host.syncNow() }
        }
    }
}

// MARK: - History

private struct HistoryIOSTab: View {
    @Bindable var host: SessionHost
    @State private var query = ""
    @State private var rawIDs: Set<String> = []
    @State private var editTarget: HistoryItem?
    @State private var teachTarget: HistoryItem?
    @State private var teachWrong = ""
    @State private var teachCorrect = ""
    @State private var saveFailed = false
    @State private var problem: String?

    @State private var matches: [HistoryItem]?

    private struct Search: Equatable {
        var query: String
        var revision: Int
    }

    var body: some View {
        NavigationStack {
            List(matches ?? host.history) { item in
                let showRaw = rawIDs.contains(item.id)
                let visibleText = showRaw || item.deliveredText.isEmpty ? item.rawText : item.deliveredText
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(item.source.displayLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(item.createdAt, style: .relative)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Text(visibleText)
                    if let problem = PhoneHistoryPresentation.problem(item) {
                        Text(problem)
                            .font(.caption.weight(.medium)).foregroundStyle(.orange)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), alignment: .leading)], alignment: .leading, spacing: 0) {
                        Button("Edit") { editTarget = item }
                        Button("Copy") {
                            UIPasteboard.general.string = visibleText
                        }
                        .disabled(visibleText.isEmpty)
                        if !item.rawText.isEmpty && !item.deliveredText.isEmpty && item.rawText != item.deliveredText {
                            Button(showRaw ? "Polished" : "Raw") {
                                if showRaw { rawIDs.remove(item.id) } else { rawIDs.insert(item.id) }
                            }
                        }
                        if item.audioRelPath != nil {
                            Button(host.playingHistoryID == item.id ? "Stop" : "Play") {
                                problem = host.togglePlayback(for: item)
                            }
                        }
                        if item.canRetry {
                            Button("Retry") {
                                Task { problem = await host.retryRecording(id: item.id) }
                            }
                        }
                        Button("+ Dictionary") {
                            teachWrong = ""
                            teachCorrect = ""
                            teachTarget = item
                        }
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 4)
            }
            .searchable(text: $query)
            .task(id: Search(query: query, revision: host.historyRevision)) {
                guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { matches = nil; return }
                // Wait for a pause in typing.
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                let found = await host.searchHistory(query)
                if !Task.isCancelled { matches = found }
            }
            .overlay {
                if matches?.isEmpty == true { ContentUnavailableView.search(text: query) }
            }
            .navigationTitle("History")
            .problemAlert($problem)
            .refreshable { await host.syncNow() }
            .sheet(item: $editTarget) { item in
                NavigationStack { HistoryEditor(host: host, item: item) }
            }
            .sheet(item: $teachTarget) { item in
                NavigationStack {
                    Form {
                        let candidates = Self.candidateWords(from: item)
                        if !candidates.isEmpty {
                            Section("Tap a misheard word") {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(candidates, id: \.self) { word in
                                            Button(word) {
                                                teachWrong = word
                                                if teachCorrect.isEmpty { teachCorrect = word }
                                            }
                                            .buttonStyle(.bordered)
                                            .font(.caption)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                        Section("Correction") {
                            TextField("Heard as", text: $teachWrong)
                            TextField("Correct spelling", text: $teachCorrect)
                        }
                    }
                    .navigationTitle("Teach Dictionary")
                    .librarySaveAlert($saveFailed)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { teachTarget = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                if host.addVocabulary(wrong: teachWrong, correct: teachCorrect) {
                                    teachTarget = nil
                                } else {
                                    saveFailed = true
                                }
                            }
                            .disabled(teachWrong.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || teachCorrect.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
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

// Editing keeps the original history entry available for recovery.
private struct HistoryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var host: SessionHost
    let item: HistoryItem
    @State private var draft: String
    @State private var instruction = ""
    @State private var busy = false
    @State private var message: String?

    init(host: SessionHost, item: HistoryItem) {
        self.host = host
        self.item = item
        _draft = State(initialValue: PhoneHistoryPresentation.editableText(item))
    }

    var body: some View {
        Form {
            Section("Text") {
                TextEditor(text: $draft).frame(minHeight: 140)
                    .accessibilityLabel("Editable text")
                if let problem = PhoneHistoryPresentation.problem(item) {
                    Text(problem).font(.footnote).foregroundStyle(.orange)
                }
                Button("Copy text") { UIPasteboard.general.string = draft }
                    .disabled(draft.isEmpty)
            }
            if !item.rawText.isEmpty {
                Section {
                    DisclosureGroup("Original transcript") {
                        Text(item.rawText).textSelection(.enabled)
                        Button("Use original") { draft = item.rawText }
                    }
                }
            }
            Section("Transform") {
                ForEach(WritingTransformPreset.allCases, id: \.self) { preset in
                    Button(preset.spec.name) { transform(preset.spec, instruction: "") }
                        .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                TextField("Custom instruction", text: $instruction, axis: .vertical)
                Button("Apply instruction") { transform(nil, instruction: instruction) }
                    .disabled(busy || instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.isEmpty)
            }
            if item.audioRelPath != nil {
                Section("Recording") {
                    Button(host.playingHistoryID == item.id ? "Stop playback" : "Play recording") {
                        message = host.togglePlayback(for: item)
                    }
                }
            }
            if item.state == .insertionUncertain {
                Text("Check the destination before copying to avoid a duplicate.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if item.canRetry {
                Section {
                    Button("Retry recording") {
                        busy = true
                        Task {
                            message = await host.retryRecording(id: item.id) ?? "Recording recovered. Check History for the result."
                            busy = false
                        }
                    }.disabled(busy)
                }
            }
            if busy { ProgressView("Processing…") }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("Edit Text")
        .navigationBarTitleDisplayMode(.inline)
        .recordingBar(host)
        .editorCancel(unsaved: draft != PhoneHistoryPresentation.editableText(item), busy: busy)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save as Note") {
                    if host.saveEditedNote(draft) { dismiss() }
                    else { message = "Couldn’t save the note. Your text is still here." }
                }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
            }
        }
    }

    private func transform(_ spec: TransformSpec?, instruction: String) {
        let source = draft
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await host.coordinator.rewriteSelection(
                    selection: source, instruction: instruction, transform: spec, source: .iPhoneApp
                )
                if draft == source { draft = result.rewrittenText }
                message = result.unchanged ? "Text unchanged." : "Transform complete. Review before copying."
                host.reloadAll()
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

// MARK: - Library

extension View {
    /// Explains why an action did not work, on the page where it was tapped.
    func problemAlert(_ problem: Binding<String?>) -> some View {
        alert(problem.wrappedValue ?? "", isPresented: Binding(
            get: { problem.wrappedValue != nil },
            set: { if !$0 { problem.wrappedValue = nil } }
        )) {
            Button("OK", role: .cancel) {}
        }
    }
}

private extension View {
    func librarySaveAlert(_ failed: Binding<Bool>) -> some View {
        alert("Couldn’t save your entry", isPresented: failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your text is still here. Check available storage and try again.")
        }
    }
}

private struct LibraryIOSTab: View {
    @Bindable var host: SessionHost
    @State private var tab = 0
    @State private var search = ""
    @State private var addingWord = false

    private var matchingWords: [VocabEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return host.vocabulary }
        return host.vocabulary.filter {
            $0.correct.localizedStandardContains(query) || $0.wrong.localizedStandardContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Library section", selection: $tab) {
                    Text("Words").tag(0)
                    Text("Snippets").tag(1)
                    Text("Tones").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal)
                .padding(.vertical, 8)

                if tab == 1 {
                    ScrollView {
                        PersonalLibraryView(database: host.database, entries: host.snippets,
                                            save: host.saveSnippet, delete: host.deleteSnippet,
                                            reload: { host.reloadAll() })
                            .padding()
                    }
                } else {
                    List {
                        if tab == 0 {
                            words
                        } else {
                            Section("Tones") {
                                ForEach(host.tones) { tone in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tone.name).font(.headline)
                                        Text(tone.instructions).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Library")
            .onAppear(perform: host.reloadVocabulary)
            .toolbar {
                if tab == 0 {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Add Word") { addingWord = true }
                    }
                }
            }
            .sheet(isPresented: $addingWord) {
                AddLibraryWordSheet { word, correction in
                    try host.saveLibraryWord(word, replacing: correction)
                    search = ""
                }
            }
            .refreshable {
                host.reloadVocabulary()
                await host.syncNow()
            }
        }
    }

    @ViewBuilder private var words: some View {
        if !host.vocabulary.isEmpty {
            Section {
                TextField("Find a word", text: $search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
            }
        }

        Section {
            if host.vocabulary.isEmpty {
                Text("Add a preferred spelling to start your word library.")
                    .foregroundStyle(.secondary)
            } else if matchingWords.isEmpty {
                Text("No matching words")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(matchingWords) { entry in
                    NavigationLink {
                        LibraryWordDetails(entry: entry, remove: host.removeLibraryEntry)
                    } label: {
                        LibraryWordLabel(entry: entry)
                    }
                }
            }
        } header: {
            Text("Your Words")
        } footer: {
            Text(host.config.hasSyncConfig
                 ? "Words sync with your other devices using this encrypted library."
                 : "Words are saved on this iPhone.")
        }
    }
}

private struct LibraryWordLabel: View {
    let entry: VocabEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.correct)
            if !entry.wrong.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Replaces “\(entry.wrong)”")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AddLibraryWordSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var word = ""
    @State private var correction = ""
    @State private var showCorrection = false
    @State private var saveFailed = false
    var save: (String, String) throws -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Preferred Spelling") {
                    TextField("Word or name", text: $word)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section {
                    DisclosureGroup("Correction (optional)", isExpanded: $showCorrection) {
                        TextField("Usually heard as", text: $correction)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } footer: {
                    if showCorrection {
                        Text("Add a correction if dictation repeatedly hears this word as something else.")
                    }
                }
            }
            .navigationTitle("Add Word")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try save(word, correction)
                            dismiss()
                        } catch {
                            saveFailed = true
                        }
                    }
                    .disabled(word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .librarySaveAlert($saveFailed)
        }
    }
}

private struct LibraryWordDetails: View {
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemoval = false
    @State private var removalFailed = false
    let entry: VocabEntry
    var remove: (VocabEntry) throws -> Void

    var body: some View {
        Form {
            Section("Preferred Spelling") {
                LibraryWordLabel(entry: entry)
            }
            Section {
                Button("Remove Word", role: .destructive) { confirmRemoval = true }
            }
        }
        .navigationTitle("Word Details")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove “\(entry.correct)”?", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("Remove Word", role: .destructive) {
                do {
                    try remove(entry)
                    dismiss()
                } catch {
                    removalFailed = true
                }
            }
        }
        .alert("Couldn’t remove the word", isPresented: $removalFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again.")
        }
    }
}

#endif
