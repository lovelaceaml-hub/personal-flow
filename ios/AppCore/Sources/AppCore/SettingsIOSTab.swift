#if os(iOS)
import MicrophoneDiagnostics
import PersonalFlowContracts
import SwiftUI
import UIKit

struct SettingsIOSTab: View {
    @Bindable var host: SessionHost
    @State private var saveFailed = false

    var body: some View {
        SettingsScreen(
            liveStreaming: Binding(
                get: { host.config.realtimeStreamingEnabled },
                set: {
                    var next = host.config
                    next.realtimeStreamingEnabled = $0
                    host.saveConfig(next)
                    saveFailed = host.lastError != nil
                }
            ),
            paired: host.config.family != nil,
            writingDatabase: host.database,
            idleTimeout: $host.idleTimeoutMinutes
        ) {
            KeyboardSetupView(sharedStorageAvailable: host.appGroup.isUsable)
        } microphone: {
            ScrollView {
                MicrophoneCheckView(begin: host.beginMicrophoneCheck, end: host.endMicrophoneCheck)
            }
            .navigationTitle("Microphone Check")
            .navigationBarTitleDisplayMode(.inline)
        } connection: {
            FamilyLinkPanel(host: host)
        }
        .alert("Couldn’t save live transcription", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        }
    }
}

private struct SettingsScreen<Keyboard: View, Microphone: View, Connection: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .title3) private var iconSize = 44.0

    @Binding var liveStreaming: Bool
    var paired: Bool
    var writingDatabase: FlowDatabase? = nil
    @Binding var idleTimeout: Int
    @ViewBuilder var keyboard: () -> Keyboard
    @ViewBuilder var microphone: () -> Microphone
    @ViewBuilder var connection: () -> Connection

    private var accent: Color {
        colorScheme == .dark
            ? Color(red: 98/255, green: 216/255, blue: 208/255)
            : Color(red: 0, green: 109/255, blue: 112/255)
    }

    private var liveStatus: String {
        guard liveStreaming else { return "Off" }
        return paired ? "Family dictation" : "Setup needed"
    }

    private var liveDescription: String {
        guard liveStreaming else { return "Transcription starts after you stop recording." }
        guard paired else { return "Scan the family code to connect live dictation." }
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

                connection()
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
                .foregroundStyle(liveStreaming && paired ? accent : Color.secondary)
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
                paired: providerConfigured,
                idleTimeout: $idleTimeout
            ) {
                KeyboardSetupView(sharedStorageAvailable: true)
            } microphone: {
                ContentUnavailableView("Microphone Check", systemImage: "waveform")
                    .navigationTitle("Microphone Check")
            } connection: {
                Section("Family dictation") {
                    Text(providerConfigured ? "Dictation anywhere" : "Scan family code")
                }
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
