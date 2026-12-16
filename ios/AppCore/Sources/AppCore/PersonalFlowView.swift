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
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Dictation")
                                    .font(.headline)
                                Text(host.isSessionWarm
                                     ? "The app is holding the mic. Tap Release Mic when you are done so other audio plays normally."
                                     : host.config.hasAnyTranscriptionKey
                                        ? "Switch to the Personal Flow keyboard and tap Dictate."
                                        : "Open Settings to connect a transcription provider.")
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
                    StatusRow(title: "Cloud Keys Provisioned", ok: host.config.hasASRKey)
                    StatusRow(title: "Encrypted Gist Sync", ok: host.config.hasSyncConfig)
                    StatusRow(title: "Microphone Access", ok: host.microphone == .granted)
                    StatusRow(title: "Shared App Group", ok: host.appGroup.isUsable)
                }
            }
            .navigationTitle("Personal Flow")
            .refreshable { await host.syncNow() }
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
            .refreshable { await host.syncNow() }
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
            .refreshable { await host.syncNow() }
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
    @State private var wrong = ""
    @State private var correct = ""
    @State private var trigger = ""
    @State private var expansion = ""
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            List {
                Picker("", selection: $tab) {
                    Text("Dictionary").tag(0)
                    Text("Snippets").tag(1)
                    Text("Tones").tag(2)
                }
                .pickerStyle(.segmented)

                if tab == 0 {
                    Section("Add Term") {
                        TextField("Misheard", text: $wrong)
                        TextField("Correct spelling", text: $correct)
                        Button("Add to Dictionary") {
                            if host.addVocabulary(wrong: wrong, correct: correct) {
                                wrong = ""
                                correct = ""
                            } else {
                                saveFailed = true
                            }
                        }
                        .disabled(wrong.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || correct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Section("Terms (\(host.vocabulary.count))") {
                        ForEach(host.vocabulary) { v in
                            HStack {
                                Text(v.wrong).foregroundStyle(.secondary)
                                Spacer()
                                Text(v.correct).bold()
                            }
                        }
                    }
                } else if tab == 1 {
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
                        ForEach(host.snippets) { s in
                            VStack(alignment: .leading) {
                                Text(s.trigger).font(.headline)
                                Text(s.expansion).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } else {
                    Section("Tones") {
                        ForEach(host.tones) { t in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.name).font(.headline)
                                Text(t.instructions).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Library")
            .librarySaveAlert($saveFailed)
            .refreshable { await host.syncNow() }
        }
    }
}

// MARK: - Settings

private struct SettingsIOSTab: View {
    @Bindable var host: SessionHost
    @State private var showScanner = false
    @State private var openAIKey = ""
    @State private var anthropicKey = ""
    @State private var groqKey = ""
    @State private var deepgramKey = ""
    @State private var keyboardPractice = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        SwipePracticeView()
                    } label: {
                        Label("Swipe check", systemImage: "keyboard")
                    }
                    TextField("Practice typing", text: $keyboardPractice, axis: .vertical)
                        .lineLimit(2...3)
                        .accessibilityLabel("Keyboard practice")
                    if !keyboardPractice.isEmpty {
                        Button("Clear Practice Text") { keyboardPractice = "" }
                    }
                } header: {
                    Text("Keyboard")
                } footer: {
                    Text("Switch to Personal Flow with the globe key. Slide across the letters of a word and lift to try Swipe to Type.")
                }

                Section("Audio") {
                    NavigationLink {
                        ScrollView {
                            MicrophoneCheckView(begin: host.beginMicrophoneCheck, end: host.endMicrophoneCheck)
                        }
                        .navigationTitle("Audio")
                        .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("Microphone check", systemImage: "waveform")
                    }
                }

                Section("Quick Setup from Mac") {
                    Button {
                        showScanner = true
                    } label: {
                        Label("Scan Mac Setup QR Code", systemImage: "qrcode.viewfinder")
                    }
                }

                Section("API Keys (Shared Keychain)") {
                    SecureField("OpenAI API Key", text: $openAIKey)
                    SecureField("Anthropic API Key (Haiku 5.5)", text: $anthropicKey)
                    SecureField("Groq API Key (Optional Turbo)", text: $groqKey)
                    SecureField("Deepgram API Key (Optional Nova-3 Live STT)", text: $deepgramKey)
                    Button("Save Keys") {
                        var next = host.config
                        next.openAIKey = openAIKey
                        next.anthropicKey = anthropicKey
                        next.groqKey = groqKey
                        next.deepgramKey = deepgramKey
                        host.saveConfig(next)
                    }
                    Toggle("Live Realtime Streaming", isOn: Binding(
                        get: { host.config.realtimeStreamingEnabled },
                        set: {
                            var next = host.config
                            next.realtimeStreamingEnabled = $0
                            host.saveConfig(next)
                        }
                    ))
                }

                Section("Encrypted Gist Sync") {
                    HStack {
                        Text("Last synced")
                        Spacer()
                        Text(host.lastSyncAt).foregroundStyle(.secondary)
                    }
                    Button(host.isSyncing ? "Syncing…" : "Sync Now") {
                        Task { await host.syncNow() }
                    }
                    .disabled(!host.config.hasSyncConfig || host.isSyncing)
                }

                Section("Flow Session") {
                    Picker("Idle Timeout", selection: $host.idleTimeoutMinutes) {
                        Text("15 minutes").tag(15)
                        Text("30 minutes").tag(30)
                        Text("1 hour").tag(60)
                        Text("2 hours").tag(120)
                    }
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                openAIKey = host.config.openAIKey
                anthropicKey = host.config.anthropicKey
                groqKey = host.config.groqKey
                deepgramKey = host.config.deepgramKey
            }
            .sheet(isPresented: $showScanner) {
                QRScannerView(
                    onScanned: { code in
                        showScanner = false
                        do {
                            try host.applyQRCode(code)
                            openAIKey = host.config.openAIKey
                            anthropicKey = host.config.anthropicKey
                            groqKey = host.config.groqKey
                            deepgramKey = host.config.deepgramKey
                        } catch {
                            // Handled gracefully
                        }
                    },
                    onCancel: { showScanner = false }
                )
            }
        }
    }
}
#endif
