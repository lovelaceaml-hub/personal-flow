#if os(iOS)
import MicrophoneDiagnostics
import PersonalFlowContracts
import SwiftUI
import UIKit

struct SettingsIOSTab: View {
    @Bindable var host: SessionHost
    @State private var showScanner = false
    @State private var settingsError: String?

    var body: some View {
        SettingsScreen(
            liveStreaming: Binding(
                get: { host.config.realtimeStreamingEnabled },
                set: {
                    var next = host.config
                    next.realtimeStreamingEnabled = $0
                    if !save(next) {
                        settingsError = "Your live transcription preference couldn’t be saved. Try again."
                    }
                }
            ),
            provider: StreamingProvider(config: host.config),
            writingDatabase: host.database,
            syncConfigured: host.config.hasSyncConfig,
            lastSyncAt: host.lastSyncAt,
            isSyncing: host.isSyncing,
            idleTimeout: $host.idleTimeoutMinutes,
            startSetup: { showScanner = true },
            syncNow: { Task { await host.syncNow() } }
        ) {
            KeyboardSetupView(sharedStorageAvailable: host.appGroup.isUsable)
        } microphone: {
            ScrollView {
                MicrophoneCheckView(begin: host.beginMicrophoneCheck, end: host.endMicrophoneCheck)
            }
            .navigationTitle("Microphone Check")
            .navigationBarTitleDisplayMode(.inline)
        } providers: {
            ProviderKeysView(savedProviders: Set(ProviderKey.allCases.filter { $0.isSaved(in: host.config) })) { provider, replacement in
                var next = host.config
                next[keyPath: provider.keyPath] = replacement
                return save(next)
            }
        }
        .sheet(isPresented: $showScanner) {
            QRScannerView(
                onScanned: { code in
                    showScanner = false
                    do {
                        try host.applyQRCode(code)
                    } catch {
                        settingsError = "Setup couldn’t be completed. Scan a fresh setup code from your Mac."
                    }
                },
                onCancel: { showScanner = false }
            )
        }
        .alert("Settings", isPresented: Binding(
            get: { settingsError != nil },
            set: { if !$0 { settingsError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(settingsError ?? "")
        }
    }

    private func save(_ config: CloudConfig) -> Bool {
        host.saveConfig(config)
        return host.lastError == nil
    }
}

private enum StreamingProvider: String {
    case deepgram = "Deepgram"
    case openAI = "OpenAI"

    // Mirrors DictationCoordinator’s provider priority. An installed key indicates
    // configuration only. The extension connects when a dictation starts.
    init?(config: CloudConfig) {
        if config.hasDeepgramKey { self = .deepgram }
        else if config.hasASRKey { self = .openAI }
        else { return nil }
    }
}

private struct SettingsScreen<Keyboard: View, Microphone: View, Providers: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .title3) private var iconSize = 44.0

    @Binding var liveStreaming: Bool
    var provider: StreamingProvider?
    var writingDatabase: FlowDatabase? = nil
    var syncConfigured: Bool
    var lastSyncAt: String
    var isSyncing: Bool
    @Binding var idleTimeout: Int
    var startSetup: () -> Void
    var syncNow: () -> Void
    @ViewBuilder var keyboard: () -> Keyboard
    @ViewBuilder var microphone: () -> Microphone
    @ViewBuilder var providers: () -> Providers

    private var accent: Color {
        colorScheme == .dark
            ? Color(red: 98/255, green: 216/255, blue: 208/255)
            : Color(red: 0, green: 109/255, blue: 112/255)
    }

    private var liveStatus: String {
        guard liveStreaming else { return "Off" }
        guard let provider else { return "Provider needed" }
        return "Configured with \(provider.rawValue)"
    }

    private var liveDescription: String {
        guard liveStreaming else { return "Transcription starts after you stop recording." }
        guard provider != nil else { return "Add a Deepgram or OpenAI key under Provider Keys." }
        return "Preview words on the keyboard while you speak. The preview can change before insertion."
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
                    Text(liveDescription)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let writingDatabase {
                    Section("Writing") {
                        NavigationLink {
                            WritingSettingsView(database: writingDatabase)
                        } label: {
                            Label("Cleanup & Prompts", systemImage: "text.badge.checkmark")
                        }
                    }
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

                Section("Connections") {
                    Button(action: startSetup) {
                        Label("Set Up from Mac", systemImage: "qrcode.viewfinder")
                    }
                    NavigationLink(destination: providers) {
                        Label("Provider Keys", systemImage: "key")
                    }
                    NavigationLink {
                        Form {
                            Section {
                                if syncConfigured {
                                    LabeledContent("Last Synced", value: lastSyncAt)
                                    Button(isSyncing ? "Syncing…" : "Sync Now", action: syncNow)
                                        .disabled(isSyncing)
                                } else {
                                    Text("Scan a setup code from your Mac to connect encrypted sync.")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .navigationTitle("Encrypted Sync")
                        .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("Encrypted Sync", systemImage: "arrow.trianglehead.clockwise.rotate.90")
                    }
                }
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
                .foregroundStyle(liveStreaming && provider != nil ? accent : Color.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct WritingSettingsView: View {
    let database: FlowDatabase
    @State private var profile = WritingProfile()
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                Picker("Cleanup strength", selection: $profile.strength) {
                    ForEach(CleanupStrength.allCases, id: \.self) { strength in
                        Text(strength.displayName).tag(strength)
                    }
                }
                Toggle("Smart formatting and lists", isOn: $profile.smartFormatting)
                    .disabled(profile.strength == .verbatim)
                Text("Say “new paragraph,” “bullet point” or “checklist item” to format dictation. Verbatim keeps the original text.")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("Structure spoken prompts", isOn: $profile.structurePrompts)
                Button("Save writing settings") {
                    do {
                        try database.setWritingProfile(profile)
                        failure = "Writing settings saved."
                    } catch {
                        failure = "Your writing settings couldn’t be saved."
                    }
                }
            } footer: {
                Text("These settings apply to new dictation. Verbatim preserves wording, Light corrects punctuation and grammar, and Concise removes redundant filler.")
            }
        }
        .navigationTitle("Writing")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { profile = database.resolveWritingProfile(forBundleID: nil) }
        .alert("Writing settings", isPresented: Binding(
            get: { failure != nil },
            set: { if !$0 { failure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: { Text(failure ?? "") }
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
                    Label("Typing & Swipe Check", systemImage: "hand.draw")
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

private enum ProviderKey: String, CaseIterable, Identifiable {
    case openAI = "OpenAI"
    case anthropic = "Anthropic"
    case groq = "Groq"
    case deepgram = "Deepgram"

    var id: Self { self }

    var keyPath: WritableKeyPath<CloudConfig, String> {
        switch self {
        case .openAI: \.openAIKey
        case .anthropic: \.anthropicKey
        case .groq: \.groqKey
        case .deepgram: \.deepgramKey
        }
    }

    func isSaved(in config: CloudConfig) -> Bool {
        switch self {
        case .openAI: config.hasASRKey
        case .anthropic: config.hasAnthropicKey
        case .groq: config.hasGroqKey
        case .deepgram: config.hasDeepgramKey
        }
    }

    var purpose: String {
        switch self {
        case .openAI: "Transcription and text cleanup"
        case .anthropic: "Text cleanup"
        case .groq: "Optional Turbo provider"
        case .deepgram: "Live transcription when streaming is enabled"
        }
    }
}

private struct ProviderKeysView: View {
    var savedProviders: Set<ProviderKey>
    var save: (ProviderKey, String) -> Bool

    var body: some View {
        Form {
            Section {
                ForEach(ProviderKey.allCases) { provider in
                    let isSaved = savedProviders.contains(provider)
                    NavigationLink {
                        ProviderKeyEditor(provider: provider, isSaved: isSaved, save: save)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(provider.rawValue)
                            Text(isSaved ? "Key saved" : "Add a key")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("Provider keys are stored in Keychain and shared with the Personal Flow keyboard.")
            }
        }
        .navigationTitle("Provider Keys")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ProviderKeyEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var replacement = ""
    @State private var confirmRemove = false
    @State private var saveFailed = false

    var provider: ProviderKey
    var isSaved: Bool
    var save: (ProviderKey, String) -> Bool

    var body: some View {
        Form {
            Section {
                SecureField(isSaved ? "Replacement API key" : "API key", text: $replacement)
                    .textContentType(nil)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save Key") { setKey(replacement.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .disabled(replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } footer: {
                Text(provider.purpose)
            }

            if isSaved {
                Section {
                    Button("Remove Key", role: .destructive) { confirmRemove = true }
                }
            }
        }
        .navigationTitle(provider.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove the \(provider.rawValue) key?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove Key", role: .destructive) { setKey("") }
        }
        .alert("Key couldn’t be saved", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again.")
        }
    }

    private func setKey(_ value: String) {
        if save(provider, value) {
            replacement = ""
            dismiss()
        } else {
            saveFailed = true
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Uses the production settings layout with in-memory state and no SessionHost side effects.
@MainActor
public enum SettingsDesignFixture {
    public static func makeViewController(
        liveStreaming: Bool = true,
        providerConfigured: Bool = true,
        colorScheme: ColorScheme = .light,
        dynamicTypeSize: DynamicTypeSize = .large
    ) -> UIViewController {
        let controller = UIHostingController(rootView: SettingsFixtureView(
            liveStreaming: liveStreaming,
            providerConfigured: providerConfigured
        )
        .environment(\.colorScheme, colorScheme)
        .environment(\.dynamicTypeSize, dynamicTypeSize))
        controller.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        controller.preferredContentSize = CGSize(width: 375, height: 812)
        return controller
    }
}

private struct SettingsFixtureView: View {
    @State var liveStreaming: Bool
    var providerConfigured: Bool
    @State private var idleTimeout = 60

    var body: some View {
        TabView(selection: .constant("Settings")) {
            ForEach(["Home", "Notes", "History", "Library"], id: \.self) { name in
                Color.clear
                    .tabItem { Label(name, systemImage: tabIcon(name)) }
                    .tag(name)
            }

            SettingsScreen(
                liveStreaming: $liveStreaming,
                provider: providerConfigured ? .deepgram : nil,
                syncConfigured: true,
                lastSyncAt: "Today at 9:41 AM",
                isSyncing: false,
                idleTimeout: $idleTimeout,
                startSetup: {},
                syncNow: {}
            ) {
                KeyboardSetupView(sharedStorageAvailable: true)
            } microphone: {
                ContentUnavailableView("Microphone Check", systemImage: "waveform")
                    .navigationTitle("Microphone Check")
            } providers: {
                ProviderKeysView(savedProviders: providerConfigured ? [.deepgram] : []) { _, _ in false }
            }
            .tabItem { Label("Settings", systemImage: "gearshape.fill") }
            .tag("Settings")
        }
    }

    private func tabIcon(_ tab: String) -> String {
        switch tab {
        case "Home": "waveform.circle.fill"
        case "Notes": "note.text"
        case "History": "clock.arrow.circlepath"
        default: "character.book.closed.fill"
        }
    }
}
#endif
#endif
