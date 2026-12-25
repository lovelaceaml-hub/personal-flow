import MicrophoneDiagnostics
import PersonalFlowContracts
import PersonalFlowCore
import SwiftUI

/// Settings in four pages: how dictation behaves, who transcribes it, the other devices, and what the Mac may read.
struct SettingsHubView: View {
    @Bindable var model: HubModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings page", selection: $model.settingsPage) {
                ForEach(HubModel.SettingsPage.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 560)
            .padding(.top, 16)
            .padding(.horizontal, 20)
            Group {
                switch model.settingsPage {
                case .dictation: DictationSettings(model: model)
                case .providers: ProviderSettings(model: model)
                case .devices: DeviceSettings(model: model)
                case .privacy: PrivacySettings(model: model)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }
}

// MARK: - Dictation

private struct DictationSettings: View {
    @Bindable var model: HubModel
    @State private var showMicrophoneCheck = false

    var body: some View {
        Form {
            Section("Keys") {
                Picker("Dictation key", selection: Binding(
                    get: { model.bindings.dictate },
                    set: { var b = model.bindings; b.dictate = $0; model.saveBindings(b) }
                )) {
                    keyChoices(dictationKeys,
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
                ClickTriggerRows(model: model)
            }
            Section("Speech") {
                Toggle("Live transcription", isOn: Binding(
                    get: { model.config.realtimeStreamingEnabled },
                    set: { value in model.updateConfig { $0.realtimeStreamingEnabled = value } }
                ))
                if model.config.realtimeStreamingEnabled, model.config.hasDeepgramKey {
                    Toggle(isOn: Binding(
                        get: { model.config.nearVoiceOnly },
                        set: { value in model.updateConfig { $0.nearVoiceOnly = value } }
                    )) {
                        Text("Leave out distant voices")
                        Text("Such as a video in the room")
                    }
                }
                Toggle("Sounds for start, stop and paste", isOn: Binding(
                    get: { model.soundCuesEnabled },
                    set: { model.setSoundCues($0) }
                ))
                LabeledContent("Microphone") { Button("Check…") { showMicrophoneCheck = true } }
            }
            Section("Writing") {
                LabeledContent("Styles, formatting and app defaults") {
                    Button("Open Writing") {
                        model.libraryPage = .writing
                        model.selectedSection = .library
                    }
                }
            }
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
    }

    /// Mouse buttons have their own row. One chosen here in an older version stays until it is changed.
    private var dictationKeys: [TriggerBinding] {
        let keys: [TriggerBinding] = [.fnGlobe, .rightCommand, .rightOption, .rightControl]
        if case .mouseButton = model.bindings.dictate { return keys + [model.bindings.dictate] }
        return keys
    }

    /// Leaves out the key the other action already uses.
    private func keyChoices(_ keys: [TriggerBinding], current: TriggerBinding, taken: TriggerBinding) -> some View {
        ForEach(keys.filter { $0 != taken || $0 == current }, id: \.self) { Text($0.displayName).tag($0) }
    }
}

// MARK: - Providers

private struct ProviderSettings: View {
    @Bindable var model: HubModel
    @State private var editing: Provider?
    @State private var typed = ""
    @State private var removing: Provider?

    enum Provider: String, CaseIterable, Identifiable {
        case openAI = "OpenAI"
        case anthropic = "Anthropic"
        case groq = "Groq"
        case deepgram = "Deepgram"

        var id: Self { self }

        var use: String {
            switch self {
            case .openAI: "Transcription and cleanup"
            case .anthropic: "Cleanup"
            case .groq: "Faster transcription and cleanup, optional"
            case .deepgram: "Live transcription"
            }
        }

        var key: WritableKeyPath<CloudConfig, String> {
            switch self {
            case .openAI: \.openAIKey
            case .anthropic: \.anthropicKey
            case .groq: \.groqKey
            case .deepgram: \.deepgramKey
            }
        }
    }

    var body: some View {
        Form {
            Section {
                ForEach(Provider.allCases) { row($0) }
            } footer: {
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
            Section("Choices") {
                Toggle("Use Groq first when its key is saved", isOn: Binding(
                    get: { model.config.groqTurboEnabled },
                    set: { value in model.updateConfig { $0.groqTurboEnabled = value } }
                ))
            }
        }
        .confirmationDialog("Remove this key?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { provider in
            Button("Remove \(provider.rawValue) key", role: .destructive) {
                if model.updateConfig(saved: "Key removed.", { $0[keyPath: provider.key] = "" }) { stopEditing() }
            }
        } message: { provider in
            Text("\(provider.rawValue) will not be used until you add a key again.")
        }
    }

    /// A saved key is never shown again. It can be replaced or removed.
    @ViewBuilder private func row(_ provider: Provider) -> some View {
        let saved = !model.config[keyPath: provider.key].isEmpty
        if editing == provider {
            VStack(alignment: .leading, spacing: 8) {
                Text(provider.rawValue)
                SecureField("Paste the \(provider.rawValue) key", text: $typed)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .onSubmit { save(provider) }
                HStack {
                    if saved { Button("Remove Key", role: .destructive) { removing = provider } }
                    Spacer()
                    Button("Cancel") { stopEditing() }.keyboardShortcut(.cancelAction)
                    Button("Save") { save(provider) }
                        .flowProminent()
                        .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        } else {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(saved ? "Key saved" : "No key").foregroundStyle(.secondary)
                    Text("·").foregroundStyle(.tertiary).accessibilityHidden(true)
                    Button(saved ? "Change" : "Add a key") {
                        typed = ""
                        editing = provider
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                    .accessibilityLabel("\(saved ? "Change" : "Add") the \(provider.rawValue) key")
                }
            } label: {
                Text(provider.rawValue)
                Text(provider.use)
            }
        }
    }

    private func save(_ provider: Provider) {
        let key = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if model.updateConfig(saved: "Key saved.", { $0[keyPath: provider.key] = key }) { stopEditing() }
    }

    private func stopEditing() {
        typed = ""
        editing = nil
    }

    private var summary: String {
        let config = model.config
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

// MARK: - Devices

private struct DeviceSettings: View {
    @Bindable var model: HubModel
    @State private var draft = ConfigDraft()
    @State private var showQRSheet = false

    var body: some View {
        Form {
            Section {
                SecureField("GitHub token (needs the gist permission)", text: $draft.typed.githubToken)
                TextField("Private gist ID", text: $draft.typed.gistID)
                HStack {
                    Button(model.isSyncing ? "Syncing…" : "Save and Sync Now") {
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
                }
            } header: {
                Text("Sync")
            } footer: {
                if let error = model.syncError {
                    Text(error).font(.caption).foregroundStyle(FlowTheme.failure)
                } else {
                    Text("Last synced: \(FlowWords.syncAge(model.lastSyncAt))").font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("iPhone") {
                LabeledContent("Set up the iPhone app") {
                    Button { showQRSheet = true } label: { Label("Show Setup Code", systemImage: "qrcode") }
                        .disabled(!model.config.hasASRKey)
                }
                LabeledContent {
                    Button(model.isResigning ? "Renewing…" : "Renew Now") { Task { await model.triggerIPhoneResign() } }
                        .disabled(model.isResigning)
                } label: {
                    if let expires = model.iphoneProfileExpiresAt {
                        Text("The iPhone app runs until \(expires.formatted(date: .abbreviated, time: .shortened))")
                    } else {
                        Text("No iPhone install recorded yet")
                    }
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

            if model.isPreview {
                Section("Family dictation") {
                    Text("Pair a separate device").foregroundStyle(.secondary)
                }
            } else {
                FamilyCloudPanel(config: model.config)
            }
        }
        .onChange(of: model.config, initial: true) { draft.follow($1) }
        .sheet(isPresented: $showQRSheet) {
            VStack(spacing: 14) {
                Text("Scan in Personal Flow on iPhone")
                    .font(.headline)
                Text("On your iPhone, open Settings and choose Set up from Mac. This code holds your keys, so show it only to your own phone.")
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
                        .accessibilityLabel("Setup code")
                } else {
                    Text("The setup code could not be made. Check that your keys are saved.")
                }
                Button("Done") { showQRSheet = false }
                    .flowProminent()
                    .keyboardShortcut(.cancelAction)
            }
            .padding(24)
            .frame(width: 360)
        }
    }

    @discardableResult
    private func save(_ fields: [ConfigDraft.Field]) -> Bool {
        model.updateConfig { draft.apply(fields, to: &$0) }
    }
}

// MARK: - Privacy and startup

private struct PrivacySettings: View {
    @Bindable var model: HubModel
    @State private var showConnections = false

    var body: some View {
        Form {
            Section("Privacy") {
                Toggle("Use the text around the cursor to improve accuracy", isOn: Binding(
                    get: { model.contextAwarenessEnabled },
                    set: { model.setContextAwareness($0) }
                ))
                LabeledContent("Calendar, reminders and sharing meetings with AI apps") {
                    Button("Choose…") { showConnections = true }
                }
            }
            Section("Startup") {
                Toggle("Open at login", isOn: Binding(
                    get: { model.launchAtLoginEnabled },
                    set: { model.setLaunchAtLogin($0) }
                ))
            }
        }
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
    }
}
