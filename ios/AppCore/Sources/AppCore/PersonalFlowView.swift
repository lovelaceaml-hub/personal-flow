#if os(iOS)
import PersonalFlowContracts
import MicrophoneDiagnostics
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
            if phase == .active { host.reloadAll() }
        }
    }
}

// MARK: - Home

private struct HomeIOSTab: View {
    @Bindable var host: SessionHost

    var body: some View {
        NavigationStack {
            List {
                FamilyLinkPanel(host: host)
                if let exp = host.profileExpiresAt {
                    let hoursLeft = exp.timeIntervalSinceNow / 3600
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: hoursLeft < 48 ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                                .foregroundStyle(hoursLeft < 48 ? .orange : .green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hoursLeft < 48 ? "iPhone Profile Expiring Soon" : "Free Signing Active")
                                    .font(.subheadline.weight(.semibold))
                                Text("Renew from the signing Mac · Expires \(exp, style: .relative)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    VStack(spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Dictation")
                                    .font(.headline)
                                Text(host.isSessionWarm
                                     ? "The app is holding the mic. Tap Release Mic when you are done so other audio plays normally."
                                     : host.config.hasAnyTranscriptionKey
                                        ? "Switch to the Personal Flow keyboard and tap the microphone."
                                        : "Scan the family code to connect dictation.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Circle()
                                .fill(host.isSessionWarm ? Color.green : Color.secondary.opacity(0.3))
                                .frame(width: 10, height: 10)
                        }

                        if host.activity != .idle {
                            HStack(spacing: 10) {
                                if case .recording(let isNote) = host.activity {
                                    Circle().fill(.red).frame(width: 8, height: 8)
                                    Text(isNote ? "Recording Quick Note…" : "Listening…")
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Text(String(format: "%d:%02d", Int(host.recordedSeconds) / 60, Int(host.recordedSeconds) % 60))
                                        .font(.subheadline.monospacedDigit())
                                    Button(role: .cancel) { host.cancelRecording() } label: {
                                        Image(systemName: "xmark.circle")
                                    }
                                    .accessibilityLabel("Cancel recording")
                                    .buttonStyle(.borderless)
                                    Button("Done") { host.stopInAppRecording() }
                                        .buttonStyle(.borderedProminent)
                                } else {
                                    ProgressView()
                                    Text("Transcribing & Polishing…")
                                        .font(.subheadline)
                                }
                            }
                            .padding(.vertical, 4)
                        } else {
                            HStack(spacing: 10) {
                                // The keyboard records on its own now; the app only holds the mic for a
                                // Quick Note. Release Mic appears only while it is holding it.
                                if host.isSessionWarm {
                                    Button {
                                        host.stopFlowSession()
                                    } label: {
                                        Label("Release Mic", systemImage: "mic.slash")
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.red)
                                }

                                Button {
                                    Task { await host.startInAppRecording(saveToNotes: true) }
                                } label: {
                                    Label("Quick Note", systemImage: "mic.badge.plus")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                    .padding(.vertical, 6)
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

                Section("Your Stats") {
                    HStack {
                        StatTile(label: "Words", value: "\(host.stats.totalWords)")
                        StatTile(label: "Speed", value: "\(host.stats.averageWPM) WPM")
                        StatTile(label: "Saved", value: "\(host.stats.estimatedMinutesSaved)m")
                        StatTile(label: "Streak", value: "\(host.stats.streakDays)d")
                    }
                }

                Section("Setup Checklist") {
                    StatusRow(title: "Microphone Access", ok: host.microphone == .granted)
                    StatusRow(title: "Shared App Group", ok: host.appGroup.isUsable)
                }
            }
            .navigationTitle("Personal Flow")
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
                                Button {
                                    host.toggleNotePin(note)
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
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await host.startInAppRecording(saveToNotes: true) }
                    } label: {
                        Image(systemName: "mic.badge.plus")
                    }
                }
            }
        }
    }
}

// MARK: - History

private struct HistoryIOSTab: View {
    @Bindable var host: SessionHost
    @State private var query = ""
    @State private var rawIDs: Set<String> = []
    @State private var teachTarget: HistoryItem?
    @State private var teachWrong = ""
    @State private var teachCorrect = ""
    @State private var saveFailed = false

    var filtered: [HistoryItem] {
        guard !query.isEmpty else { return host.history }
        return host.history.filter {
            $0.deliveredText.localizedCaseInsensitiveContains(query) || $0.rawText.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List(filtered) { item in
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
                    HStack(spacing: 14) {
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
                                host.toggleAudioPlayback(for: item)
                            }
                        }
                        if item.state == .failedRetryable && item.audioRelPath != nil {
                            Button("Retry") {
                                Task { await host.retryRecording(id: item.id) }
                            }
                        }
                        Button("+ Dictionary") {
                            teachWrong = ""
                            teachCorrect = ""
                            teachTarget = item
                        }
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 4)
            }
            .searchable(text: $query)
            .navigationTitle("History")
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

// MARK: - Library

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
    @State private var trigger = ""
    @State private var expansion = ""
    @State private var saveFailed = false

    private var matchingWords: [VocabEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return host.vocabulary }
        return host.vocabulary.filter {
            $0.correct.localizedStandardContains(query) || $0.wrong.localizedStandardContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Library section", selection: $tab) {
                    Text("Words").tag(0)
                    Text("Snippets").tag(1)
                    Text("Tones").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if tab == 0 {
                    words
                } else if tab == 1 {
                    snippets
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
            .librarySaveAlert($saveFailed)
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

    private var snippets: some View {
        Group {
            Section("Add Snippet") {
                TextField("Spoken trigger", text: $trigger)
                TextField("Exact expansion", text: $expansion)
                Button("Add Snippet") {
                    if host.addSnippet(trigger: trigger, expansion: expansion) {
                        trigger = ""
                        expansion = ""
                    } else {
                        saveFailed = true
                    }
                }
                .disabled(trigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || expansion.isEmpty)
            }
            Section("Snippets (\(host.snippets.count))") {
                ForEach(host.snippets) { snippet in
                    VStack(alignment: .leading) {
                        Text(snippet.trigger).font(.headline)
                        Text(snippet.expansion).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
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

// MARK: - Settings

private struct SettingsIOSTab: View {
    @Bindable var host: SessionHost
    @State private var saveFailed = false

    private var route: FamilyStreamingRoute {
        guard let family = host.config.family else { return .unpaired }
        guard host.config.hasDeepgramKey else { return .unavailable }
        return family.isCloud ? .cloud : .home
    }

    var body: some View {
        FamilySettingsScreen(
            liveStreaming: Binding(
                get: { host.config.realtimeStreamingEnabled },
                set: { enabled in
                    guard route.isConfigured else { return }
                    var next = host.config
                    next.realtimeStreamingEnabled = enabled
                    host.saveConfig(next)
                    saveFailed = host.lastError != nil
                }
            ),
            route: route,
            idleTimeout: $host.idleTimeoutMinutes
        ) {
            KeyboardSetupView(sharedStorageAvailable: host.appGroup.isUsable)
        } microphone: {
            ScrollView {
                MicrophoneCheckView(begin: host.beginMicrophoneCheck, end: host.endMicrophoneCheck)
            }
            .navigationTitle("Microphone Check")
            .navigationBarTitleDisplayMode(.inline)
        } familyPanel: {
            FamilyLinkPanel(host: host)
        }
        .alert("Live transcription preference couldn’t be saved", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again.")
        }
    }
}

private enum FamilyStreamingRoute: Equatable {
    case unpaired, unavailable, cloud, home

    var isConfigured: Bool { self == .cloud || self == .home }
}

private struct FamilySettingsScreen<Keyboard: View, Microphone: View, FamilyPanel: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .title3) private var iconSize = 44.0

    @Binding var liveStreaming: Bool
    var route: FamilyStreamingRoute
    @Binding var idleTimeout: Int
    @ViewBuilder var keyboard: () -> Keyboard
    @ViewBuilder var microphone: () -> Microphone
    @ViewBuilder var familyPanel: () -> FamilyPanel

    private var accent: Color {
        colorScheme == .dark
            ? Color(red: 98/255, green: 216/255, blue: 208/255)
            : Color(red: 0, green: 109/255, blue: 112/255)
    }

    private var liveStatus: String {
        switch route {
        case .unpaired: "Family setup needed"
        case .unavailable: "Family streaming unavailable"
        case .cloud: liveStreaming ? "Configured for family cloud" : "Off"
        case .home: liveStreaming ? "Configured for home Wi-Fi" : "Off"
        }
    }

    private var liveDescription: String {
        switch route {
        case .unpaired: return "Scan a family code below to set up live transcription."
        case .unavailable: return "Check your family connection below."
        case .cloud, .home:
            return liveStreaming
                ? "Preview words while you speak when your family connection is available."
                : "Dictate as usual. Words appear after you stop recording."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            waveform
                            statusText.fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            waveform
                            statusText
                        }
                    }
                    .padding(.vertical, 10)

                    Toggle("Stream while recording", isOn: $liveStreaming)
                        .disabled(!route.isConfigured)
                    Text(liveDescription)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section("Keyboard & Audio") {
                    NavigationLink(destination: keyboard) {
                        Label("Keyboard Setup & Practice", systemImage: "keyboard")
                    }
                    NavigationLink(destination: microphone) {
                        Label("Microphone Check", systemImage: "waveform")
                    }
                    Picker(selection: $idleTimeout) {
                        Text("15 minutes").tag(15)
                        Text("30 minutes").tag(30)
                        Text("1 hour").tag(60)
                        Text("2 hours").tag(120)
                    } label: {
                        Label("Idle Timeout", systemImage: "timer")
                    }
                }

                familyPanel()
            }
            .navigationTitle("Settings")
            .tint(accent)
        }
    }

    private var waveform: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(accent)
            .overlay {
                let heights = [0.24, 0.42, 0.58, 0.42, 0.24]
                HStack(spacing: 3) {
                    ForEach(heights.indices, id: \.self) { index in
                        Capsule().frame(width: iconSize * 0.07, height: iconSize * heights[index])
                    }
                }
                .foregroundStyle(colorScheme == .dark ? .black : .white)
            }
            .frame(width: iconSize, height: iconSize)
            .accessibilityHidden(true)
    }

    private var statusText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Live Transcription")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(liveStatus)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(liveStreaming && route.isConfigured ? accent : Color.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct KeyboardSetupView: View {
    @Environment(\.openURL) private var openURL
    @State private var keyboardPractice = ""
    var sharedStorageAvailable: Bool

    var body: some View {
        Form {
            Section("Add Personal Flow") {
                Text("1. Open iPhone Settings → General → Keyboard → Keyboards.")
                Text("2. Tap Add New Keyboard and choose Personal Flow.")
                Text("3. Tap Personal Flow and turn on Allow Full Access for cloud dictation.")
                Text("4. In a text field, hold the globe key and choose Personal Flow.")
            }

            Section {
                TextField("Type here", text: $keyboardPractice, axis: .vertical)
                    .lineLimit(2...3)
                    .accessibilityLabel("Keyboard practice")
                if !keyboardPractice.isEmpty {
                    Button("Clear Practice Text") { keyboardPractice = "" }
                }
                NavigationLink {
                    SwipePracticeView()
                } label: {
                    Label("Swipe Check", systemImage: "hand.draw")
                }
            } header: {
                Text("Practice")
            } footer: {
                Text("Switch keyboards here and try typing or swipe across a word’s letters. Tap the Personal Flow waveform to test dictation.")
            }

            Section {
                LabeledContent("App Shared Storage", value: sharedStorageAvailable ? "Available" : "Unavailable")
                Button("Open Personal Flow in iPhone Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text("Confirm Allow Full Access under Keyboards in iPhone Settings. Use Microphone Check for the app’s audio input.")
            }
        }
        .navigationTitle("Keyboard Setup")
        .navigationBarTitleDisplayMode(.inline)
    }
}


#if DEBUG && targetEnvironment(simulator)
/// In-memory review of the shared layout. The family panel below uses fictional state.
@MainActor
public enum SettingsDesignFixture {
    public static func makeViewController(
        liveStreaming: Bool = true,
        providerConfigured: Bool = true,
        colorScheme: ColorScheme = .light,
        dynamicTypeSize: DynamicTypeSize = .large,
        isCloud: Bool = true,
        offlineReady: Bool = true
    ) -> UIViewController {
        let route: FamilyStreamingRoute = providerConfigured ? (isCloud ? .cloud : .home) : .unpaired
        let controller = UIHostingController(rootView: FamilySettingsFixture(
            liveStreaming: liveStreaming,
            route: route,
            offlineReady: offlineReady
        )
        .environment(\.colorScheme, colorScheme)
        .environment(\.dynamicTypeSize, dynamicTypeSize))
        controller.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        controller.preferredContentSize = CGSize(width: 375, height: 812)
        return controller
    }
}

private struct FamilySettingsFixture: View {
    @State var liveStreaming: Bool
    var route: FamilyStreamingRoute
    var offlineReady: Bool
    @State private var idleTimeout = 60

    var body: some View {
        TabView(selection: .constant("Settings")) {
            Color.clear.tabItem { Label("Home", systemImage: "waveform.circle.fill") }.tag("Home")
            Color.clear.tabItem { Label("Notes", systemImage: "note.text") }.tag("Notes")
            Color.clear.tabItem { Label("History", systemImage: "clock.arrow.circlepath") }.tag("History")
            Color.clear.tabItem { Label("Library", systemImage: "character.book.closed.fill") }.tag("Library")
            FamilySettingsScreen(
                liveStreaming: $liveStreaming,
                route: route,
                idleTimeout: $idleTimeout
            ) {
                KeyboardSetupView(sharedStorageAvailable: true)
            } microphone: {
                ContentUnavailableView("Microphone Check", systemImage: "waveform")
                    .navigationTitle("Microphone Check")
            } familyPanel: {
                Section("Family dictation") {
                    if route.isConfigured {
                        Label(route == .cloud ? "Dictation anywhere" : "Home Wi-Fi dictation",
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Button("Check connection") {}.disabled(true)
                        Button("Disconnect this phone", role: .destructive) {}.disabled(true)
                    }
                    if route != .cloud {
                        Button("Scan family code", systemImage: "qrcode.viewfinder") {}.disabled(true)
                    }
                    if offlineReady {
                        Label("English offline backup enabled", systemImage: "iphone")
                    } else {
                        Button("Enable offline English dictation") {}.disabled(true)
                    }
                }
            }
            .tabItem { Label("Settings", systemImage: "gearshape.fill") }
            .tag("Settings")
        }
    }
}
#endif
#endif
