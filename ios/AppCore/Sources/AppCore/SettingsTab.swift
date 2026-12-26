#if os(iOS)
import MicrophoneDiagnostics
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Every setting on one page, each row with its state, so nothing has to be opened to check it.
struct SettingsTab: View {
    @Bindable var host: SessionHost
    @State private var scanning = false
    @State private var problem: String?
    @State private var newKey = ""
    /// Unfinished practice. It ends when the person leaves its page, not when the phone folds.
    @State private var practiceRun = SwipePracticeSession()
    @State private var keyboardPractice = ""

    var body: some View {
        Panes(host: host, showsMain: Binding(
            get: { host.settingsPage != nil }, set: { if !$0 { host.settingsPage = nil } }
        )) { arrangement in
            let open = arrangement == .single ? nil : host.settingsPage ?? .keyboard
            List {
                Section {
                    ContinuousSwitch(host: host, problem: $problem)
                    SettingsSwitch(title: "Live transcription", line: liveStatus, isOn: liveTranscription)
                    if host.config.realtimeStreamingEnabled, host.config.hasDeepgramKey {
                        SettingsSwitch(title: "Leave out distant voices", line: "Such as a video in the room", isOn: nearVoiceOnly)
                    }
                    WritingSwitches(database: host.database, problem: $problem)
                } header: {
                    Text("Dictation")
                } footer: {
                    Text("With Continuous dictation the microphone stays on after you leave the keyboard, and iPhone shows its orange dot. It stops by itself after just under 4 minutes. Open a keyboard or Personal Flow to stop it sooner. Between dictations the microphone is off.")
                }
                HiddenSoundSection(host: host)
                Section("Touch and sound") {
                    SavedSwitch(title: "Keyboard feedback", line: "A light tap for each key", problem: $problem,
                                read: { host.database.hasKeyboardFeedback }, save: host.database.setKeyboardFeedback)
                    SavedSwitch(title: "Interaction sounds", line: "A short sound when dictation starts and stops", problem: $problem,
                                read: { host.database.hasInteractionSounds }, save: host.setInteractionSounds)
                }
                Section {
                    row("Keyboard", host.appGroup.isUsable ? "Turn it on and try it" : "Not connected", page: .keyboard, open: open,
                        needsAttention: !host.appGroup.isUsable)
                    row("Microphone", microphone, page: .microphone, open: open, needsAttention: host.microphone == .denied)
                    if host.isFamilyPhone {
                        let connected = host.config.family != nil
                        row("Family connection", connected ? "Connected" : "Scan the code on the Mac", page: .family, open: open, needsAttention: !connected)
                    } else {
                        row("Sync", sync, page: .sync, open: open, needsAttention: host.syncError != nil)
                        Button { scanning = true } label: { SettingsRow(title: "Set up from Mac", line: "Scan the code on your Mac") }
                            .buttonStyle(.plain)
                    }
                    row("Typing and swipe practice", "See how many words come out right", page: .practice, open: open)
                } header: {
                    Text("This iPhone")
                } footer: {
                    if let expires = host.profileExpiresAt {
                        Text("Works until \(expires.formatted(date: .abbreviated, time: .shortened)). It renews by itself near \(host.isFamilyPhone ? "the family’s" : "your") Mac on the same Wi-Fi.")
                    }
                }
                if !host.isFamilyPhone {
                    Section {
                        ForEach(ProviderKey.allCases) { provider in
                            let saved = provider.isSaved(in: host.config)
                            row(provider.rawValue, host.keysUnavailable ? nil : saved ? "Key saved" : "Add a key",
                                page: .provider(provider), open: open)
                        }
                    } header: {
                        Text("Providers")
                    } footer: {
                        if host.keysUnavailable {
                            Text("Your saved keys can’t be read right now. Close Personal Flow and open it again.").foregroundStyle(FlowTheme.attention)
                        }
                    }
                }
            }
            .paneList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .sidePageBack(host)
        } main: { arrangement in
            Lingering(value: host.settingsPage ?? (arrangement == .single ? nil : .keyboard), isOn: arrangement == .single) { page in
                if let page {
                    detail(page) { if arrangement == .single { host.settingsPage = nil } }
                }
            }
            .paneList()
        }
        .onChange(of: host.settingsPage) { _, page in
            newKey = ""
            if page != .practice { practiceRun = SwipePracticeSession() }
            if page != .keyboard, page != nil { keyboardPractice = "" }
        }
        // A sheet would hide that the microphone is on, and how to go back.
        .onChange(of: host.activity) { _, activity in if activity == .recording { scanning = false } }
        .sheet(isPresented: $scanning) {
            QRScannerView(
                onScanned: { code in
                    scanning = false
                    Task {
                        do { try await host.applyQRCode(code) } catch { problem = error.localizedDescription }
                    }
                },
                onCancel: { scanning = false }
            )
        }
        .problemAlert($problem)
    }

    // MARK: State of each row

    private var liveTranscription: Binding<Bool> {
        Binding(get: { host.config.realtimeStreamingEnabled }, set: { enabled in
            problem = host.updateConfig { $0.realtimeStreamingEnabled = enabled }
        })
    }

    private var nearVoiceOnly: Binding<Bool> {
        Binding(get: { host.config.nearVoiceOnly }, set: { enabled in
            problem = host.updateConfig { $0.nearVoiceOnly = enabled }
        })
    }

    private var liveStatus: String {
        guard host.config.realtimeStreamingEnabled else { return "Off. Words appear after you tap Done." }
        // Live words come from Deepgram only. Without its key the recording is transcribed after Done.
        guard !host.config.hasDeepgramKey else { return "On · Deepgram" }
        return host.isFamilyPhone ? "Needs the family connection" : "Needs a Deepgram key"
    }

    private var microphone: String {
        switch host.microphone {
        case .granted: "Allowed"
        case .denied: "Not allowed"
        default: "Not asked yet"
        }
    }

    private var sync: String {
        guard host.config.hasSyncConfig else { return "Off" }
        if host.isSyncing { return "Syncing…" }
        return host.syncError == nil ? FlowWords.syncAge(host.lastSyncAt) : "Did not finish"
    }

    private func row(_ title: String, _ value: String?, page: SettingsPage, open: SettingsPage?, needsAttention: Bool = false) -> some View {
        Button { host.settingsPage = page } label: {
            SettingsRow(title: title, line: value, needsAttention: needsAttention)
        }
        .buttonStyle(.plain)
        .selectedRow(open == page)
    }

    // MARK: Pages

    @ViewBuilder private func detail(_ page: SettingsPage, done: @escaping () -> Void) -> some View {
        switch page {
        case .keyboard:
            KeyboardPage(practice: $keyboardPractice).navigationTitle("Keyboard")
        case .microphone:
            ScrollView { MicrophoneCheckView(begin: host.beginMicrophoneCheck, end: host.endMicrophoneCheck) }
                .background(Color(.systemGroupedBackground))
                .navigationTitle("Microphone")
        case .sync:
            SyncPage(host: host).navigationTitle("Sync")
        case .family:
            FamilyPage(host: host, problem: $problem) { scanning = true }.navigationTitle("Family connection")
        case .practice:
            SwipePracticeView(session: $practiceRun)
        case .provider(let provider):
            ProviderPage(provider: provider, isSaved: provider.isSaved(in: host.config), key: $newKey) { value in
                problem = host.updateConfig { $0[keyPath: provider.keyPath] = value }
                guard problem == nil else { return }
                newKey = ""
                done()
            }
            .id(provider)
            .navigationTitle(provider.rawValue)
        }
    }
}

private struct SettingsRow: View {
    let title: String
    let line: String?
    var needsAttention = false

    var body: some View {
        HStack(spacing: 8) {
            SettingsWords(title: title, line: line, needsAttention: needsAttention)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .frame(minHeight: 24)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The name of a setting, and one line that says how it stands or what it does.
private struct SettingsWords: View {
    let title: String
    let line: String?
    var needsAttention = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let line {
                Text(line).font(.footnote).foregroundStyle(needsAttention ? AnyShapeStyle(FlowTheme.attention) : AnyShapeStyle(.secondary))
            }
        }
    }
}

private struct SettingsSwitch: View {
    let title: String
    let line: String
    let isOn: Binding<Bool>

    var body: some View { Toggle(isOn: isOn) { SettingsWords(title: title, line: line) } }
}

/// Whether a recording goes on when its keyboard hides. The keyboard reads it at the start of each dictation.
private struct ContinuousSwitch: View {
    let host: SessionHost
    @Binding var problem: String?
    @State private var changes = 0

    var body: some View {
        let _ = changes // The saved value is the only one, so a change draws the row again.
        SettingsSwitch(title: "Continuous dictation", line: "Keep talking while you change pages or apps", isOn: Binding(
            get: { host.database.getSettingBool(ContinuousDictation.enabledSetting, default: false) },
            set: { enabled in
                problem = host.setContinuousDictation(enabled)
                changes += 1
            }
        ))
    }
}

/// A switch for a value that the keyboard uses too.
private struct SavedSwitch: View {
    @Environment(\.scenePhase) private var scenePhase // Read again after a visit to the keyboard.
    let title: String
    let line: String
    @Binding var problem: String?
    let read: () -> Bool
    let save: (Bool) throws -> Void
    @State private var changes = 0

    var body: some View {
        let _ = (changes, scenePhase) // The saved value is the only one, so a change draws the row again.
        SettingsSwitch(title: title, line: line, isOn: Binding(get: read, set: { isOn in
            do { try save(isOn) } catch { problem = "\(title) could not be changed. Try again." }
            changes += 1
        }))
    }
}

/// How spoken layout is handled. Changes save themselves.
private struct WritingSwitches: View {
    @Environment(\.scenePhase) private var scenePhase
    let database: FlowDatabase
    @Binding var problem: String?
    @State private var changes = 0

    /// Read each time, because the keyboard's own settings change the same choices.
    private var current: WritingProfile { database.resolveWritingProfile(forBundleID: nil) }

    var body: some View {
        // Draws again after a change here and when the person comes back from the keyboard.
        let _ = (changes, scenePhase)
        SettingsSwitch(title: "Smart formatting", line: "Say “new paragraph,” “bullet point” or “checklist item”", isOn: value(\.smartFormatting))
        SettingsSwitch(title: "Listen for “structure prompt:”", line: "Say it first to write one dictation as an AI prompt", isOn: value(\.structurePrompts))
    }

    private func value(_ key: WritableKeyPath<WritingProfile, Bool>) -> Binding<Bool> {
        Binding(get: { current[keyPath: key] }, set: { new in
            do {
                try database.updateWritingProfile { $0[keyPath: key] = new }
                changes += 1
            } catch { problem = "Your writing settings could not be saved." }
        })
    }
}

private struct SyncPage: View {
    let host: SessionHost

    var body: some View {
        Form {
            if host.config.hasSyncConfig {
                Section {
                    LabeledContent("Last synced", value: FlowWords.syncAge(host.lastSyncAt))
                    Button(host.isSyncing ? "Syncing…" : "Sync Now") { Task { await host.syncNow() } }.disabled(host.isSyncing)
                } footer: {
                    if let error = host.syncError { Text(error).foregroundStyle(FlowTheme.failure) }
                }
            } else {
                Text("Scan a setup code from your Mac to turn on sync.").foregroundStyle(.secondary)
            }
        }
    }
}

private struct KeyboardPage: View {
    @Environment(\.openURL) private var openURL
    @Binding var practice: String

    var body: some View {
        Form {
            Section("Turn it on") {
                Text("1. In iPhone Settings, open General, Keyboard, Keyboards.")
                Text("2. Tap Add New Keyboard and choose Personal Flow.")
                Text("3. Tap Personal Flow and turn on Allow Full Access.")
                Button("Open iPhone Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
            Section("Try it") {
                TextField("Hold the globe key, choose Personal Flow", text: $practice, axis: .vertical)
                    .lineLimit(2...4)
                    .accessibilityLabel("Keyboard practice")
                if !practice.isEmpty { Button("Clear") { practice = "" } }
            }
        }
    }
}

private struct ProviderPage: View {
    let provider: ProviderKey
    let isSaved: Bool
    @Binding var key: String
    let save: (String) -> Void
    @State private var confirming = false

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                SecureField(isSaved ? "New key" : "Key", text: $key)
                    .textContentType(nil)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save Key") { save(trimmed) }.disabled(trimmed.isEmpty)
            } header: {
                Text(provider.purpose)
            } footer: {
                Text("Stays in this iPhone’s Keychain. The keyboard uses it too.")
            }
            if isSaved {
                Button("Remove Key", role: .destructive) { confirming = true }
                    .confirmationDialog("Remove the \(provider.rawValue) key?", isPresented: $confirming, titleVisibility: .visible) {
                        Button("Remove Key", role: .destructive) { save("") }
                    }
            }
        }
    }
}
#endif
