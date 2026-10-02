#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// The container app.
///
/// **Phase 3B changed what this app is for.** It used to be a launcher: its whole first
/// screen was "Start a session", because the keyboard could not dictate without one.
/// Anthony's verdict on that was *"It just says to open it up to start a session… I want to
/// be able to use it the same way that Wispr Flow is done."* The keyboard now records and
/// uploads on its own, so this is a **console** — history, dictionary, snippets, settings —
/// and the only reason to open it is to look something up or fix something.
///
/// The app keeps its own dictate button (sometimes the phone is in his hand and the
/// keyboard is not on screen) and it keeps the spool and the retries, including for
/// recordings the keyboard could not deliver.
public struct PersonalFlowView: View {
    @State private var host: SessionHost
    @State private var console: ConsoleStore
    @State private var pairingCode = ""
    @State private var pairingError: String?
    @State private var pairing = false
    @State private var endpointText = ""
    @State private var editingEndpoint = false
    @State private var setup: KeyboardSetupStatus = .init(step: .addTheKeyboard, lastSeen: nil, memorySummary: nil)

    public init(host: SessionHost) {
        _host = State(initialValue: host)
        _console = State(initialValue: ConsoleStore(credentials: host.credentials))
    }

    public var body: some View {
        Group {
            if host.credentials.isPaired {
                console_
            } else {
                NavigationStack { pairingScreen.navigationTitle("Personal Flow") }
            }
        }
        .task {
            refreshSetup()
            // Restored after the Phase 3B review found it dropped in the rewrite. Without
            // it nothing ever presents the microphone prompt, the dictate button is enabled
            // and does nothing, and — worse — an app with no recorded decision never gets a
            // row in Settings, so there is nothing to switch on either. This is the same
            // shape as the Phase 1 Mac bug that cost a walkthrough.
            if host.microphone == .undetermined { await host.requestMicrophone() }
            await host.refreshOfflineAvailability()
        }
    }

    private var console_: some View {
        TabView {
            Tab("Home", systemImage: "house") {
                NavigationStack { homeTab.navigationTitle("Personal Flow") }
            }
            Tab("Dictionary", systemImage: "character.book.closed") {
                NavigationStack { DictionaryTab(console: console).navigationTitle("Dictionary") }
            }
            Tab("Snippets", systemImage: "text.badge.plus") {
                NavigationStack { SnippetsTab(console: console).navigationTitle("Snippets") }
            }
            Tab("Settings", systemImage: "gearshape") {
                NavigationStack { settingsScreen.navigationTitle("Settings") }
            }
        }
    }

    // MARK: - Home

    private var homeTab: some View {
        List {
            Section {
                Text(PFIdentity.current?.displayName ?? setup.displayName)
                    .font(.headline)
                Text("TEST BUILD — quality parity")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.orange)
                Text(setup.identityConfigured ? "Identity configured" : "Identity unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !setup.isReady { setupSection }
            dictateSection
            if let last = host.lastDictation { resultSection(last) }
            if host.pendingCount > 0 { pendingSection }
            historySection
        }
        .refreshable {
            refreshSetup()
            await console.loadHistory()
        }
        .task {
            if console.historyState == .idle { await console.loadHistory() }
        }
    }

    /// History, grouped by day, newest first — the shape of the reference app's Home tab.
    @ViewBuilder
    private var historySection: some View {
        switch console.historyState {
        case .loading where console.history.isEmpty:
            Section("History") { ProgressView() }
        case .failed(let message):
            Section("History") {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
                Button("Try again") { Task { await console.loadHistory() } }
            }
        default:
            if console.history.isEmpty {
                Section("History") {
                    Text("Nothing dictated yet.").font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                ForEach(groupedHistory, id: \.day) { group in
                    Section(dayTitle(group.day)) {
                        ForEach(group.items) { item in
                            HistoryRow(item: item, console: console)
                        }
                    }
                }
            }
        }
    }

    private var groupedHistory: [(day: Date, items: [ConsoleClient.HistoryItem])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: console.history) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { (day: $0, items: groups[$0] ?? []) }
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month().day())
    }

    // MARK: - Setup card

    private func refreshSetup() {
        setup = KeyboardSetupStatus.current(isPaired: host.credentials.isPaired)
    }

    /// The card that replaces Phase 3's silent dead end. It only appears while something is
    /// genuinely unfinished, and it names the one next step rather than the whole checklist.
    private var setupSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label(setup.title, systemImage: "keyboard.badge.ellipsis")
                    .font(.headline)
                Text(setup.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Finish setup") { openSettings() }
                        .buttonStyle(.borderedProminent)
                    Button("Check again") { refreshSetup() }
                }
                .padding(.top, 2)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Keyboard")
        }
    }

    // MARK: - Dictate (the app's own button)

    private var dictateSection: some View {
        Section {
            VStack(spacing: 10) {
                Button {
                    switch host.activity {
                    case .recording: host.stopDictationFromApp()
                    case .idle: host.startDictationFromApp()
                    default: break
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(recordTint.opacity(0.18))
                            .frame(width: 96, height: 96)
                            .scaleEffect(1 + CGFloat(host.inputLevel) * 0.35)
                            .animation(.easeOut(duration: 0.15), value: host.inputLevel)
                        Image(systemName: recordSymbol)
                            .font(.system(size: 38))
                            .foregroundStyle(recordTint)
                    }
                }
                .buttonStyle(.plain)
                .disabled(host.microphone == .denied)

                Text(activityText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)

            if let error = host.lastError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        } footer: {
            Text("You don't need this app open to dictate — tap Start on the Personal Flow "
                 + "keyboard in any app. This button is here for when the phone is already in your hand.")
        }
    }

    private var recordSymbol: String {
        switch host.activity {
        case .recording: return "stop.fill"
        case .uploading, .transcribingOnDevice: return "ellipsis"
        case .idle: return "mic.fill"
        }
    }

    private var recordTint: Color {
        switch host.activity {
        case .recording: return .red
        case .uploading, .transcribingOnDevice: return .orange
        case .idle: return host.microphone == .denied ? .secondary : .accentColor
        }
    }

    private var activityText: String {
        switch host.activity {
        case .recording: return String(format: "Listening… %.1fs", host.recordedSeconds)
        case .uploading: return "Sending to the Mac…"
        case .transcribingOnDevice: return "Mac unreachable — writing it out on this iPhone"
        case .idle:
            if host.microphone == .denied {
                return "The microphone is off — Settings › Personal Flow › Microphone"
            }
            switch host.reachability {
            case .reachable: return "Tap to dictate"
            case .unreachable: return "Tap to dictate · the Mac is not reachable right now"
            case .unauthorized: return "This iPhone is no longer paired — pair it again in Settings"
            case .notPaired: return "Not paired"
            }
        }
    }

    private func resultSection(_ last: SessionHost.Delivered) -> some View {
        Section("Last dictation") {
            Text(last.text).font(.body).textSelection(.enabled)
            if last.offline {
                Label("Written on this iPhone — the Mac will clean it up when it can",
                      systemImage: "iphone.gen3")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if !last.isPolished {
                Label("Sent through as-is — the cleanup didn't finish in time",
                      systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            CopyButton(text: last.text)
        }
    }

    private var pendingSection: some View {
        Section("Waiting for the Mac") {
            Label(
                "\(host.pendingCount) recording\(host.pendingCount == 1 ? "" : "s") saved on this iPhone",
                systemImage: "tray.full"
            )
            .font(.callout)
            if host.stuckCount > 0 {
                // Saying "they will be sent as soon as the Mac is reachable" while some of
                // them never can be would be a comfortable lie. Name the ones that are
                // stuck instead. (Found by the Phase 3 review.)
                Label(
                    "\(host.stuckCount) of them the Mac keeps refusing — those will not be sent",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(.orange)
                Text("They stay on this iPhone for two weeks in case they are needed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if host.pendingCount > host.stuckCount {
                Text("The rest will be sent as soon as the Mac is reachable. "
                     + "This includes anything the keyboard could not send.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button("Try again now") { host.retryPending() }
        }
    }

    // MARK: - Pairing

    private var pairingScreen: some View {
        Form {
            Section {
                Text("Personal Flow dictates on this iPhone using your own Mac. "
                     + "Nothing you say goes to any company.")
                .font(.callout)
            }

            Section("Pair with the Mac") {
                Text("On the Mac, open Personal Flow's settings, go to **Phone**, and press "
                     + "**Show pairing code**. Type those six digits here.")
                .font(.footnote)
                .foregroundStyle(.secondary)

                TextField("000000", text: $pairingCode)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .font(.system(size: 34, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .onChange(of: pairingCode) { _, new in
                        // Digits only, six of them. Typing a seventh should do nothing
                        // rather than silently ruin a code he entered correctly.
                        let digits = new.filter(\.isNumber)
                        pairingCode = String(digits.prefix(6))
                    }

                if let pairingError {
                    Text(pairingError).font(.footnote).foregroundStyle(.red)
                }

                Button(pairing ? "Pairing…" : "Pair this iPhone") { pair() }
                    .disabled(pairingCode.count != 6 || pairing)
            }

            Section("The Mac's address") {
                Text(host.credentials.endpoint.displayText)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                Button("Change address") {
                    endpointText = host.credentials.endpoint.displayText
                    editingEndpoint = true
                }
            }
        }
        .alert("The Mac's address", isPresented: $editingEndpoint) {
            TextField("https://…", text: $endpointText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let endpoint = DaemonEndpoint(text: endpointText) {
                    host.setEndpoint(endpoint)
                    pairingError = nil
                } else {
                    pairingError = "That is not an https address."
                }
            }
        } message: {
            Text("This is the Tailscale address the Mac serves Personal Flow on. It must start with https.")
        }
    }

    private func pair() {
        pairing = true
        pairingError = nil
        Task {
            switch await host.pair(code: pairingCode) {
            case .success:
                pairingCode = ""
                // The token changed, so anything holding a client built from the old one
                // would keep answering "not paired" until the app was relaunched.
                console.refreshClient()
                refreshSetup()
                await console.loadHistory()
            case .failure(let error):
                pairingError = error.message
            }
            pairing = false
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - Settings

    private var settingsScreen: some View {
        Form {
            Section("Keyboard") {
                LabeledContent("Status", value: setup.title)
                Text(setup.detail).font(.caption).foregroundStyle(.secondary)
                if let seen = setup.lastSeen {
                    LabeledContent("Last used", value: seen.formatted(.relative(presentation: .named)))
                        .font(.footnote)
                }
                if let memory = setup.memorySummary {
                    // The Phase 0B/3B extension memory gate, readable without a debugger.
                    LabeledContent("Keyboard memory", value: memory).font(.footnote)
                }
                Button("Open Settings") { openSettings() }
                Button("Check again") { refreshSetup() }
            }

            Section("When the Mac is not reachable") {
                if let availability = host.offlineAvailability {
                    LabeledContent("On-device transcription",
                                   value: availability.isReady ? "Ready" : "Not ready")
                    Text(availability.detail).font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView().task { await host.refreshOfflineAvailability() }
                }
                Text("Used only when the Mac cannot be reached, and only by this app — the "
                     + "keyboard never runs a model. Anything it writes is marked as such "
                     + "and sent to the Mac properly later.")
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("The Mac") {
                LabeledContent("Address", value: host.credentials.endpoint.displayText)
                    .font(.footnote)
                LabeledContent("Status", value: reachabilityText)
                if let device = host.credentials.pairedDevice {
                    LabeledContent("Paired as", value: device.deviceName)
                }
                Button("Check now") { Task { await host.refreshReachability() } }
                Button("Change address") {
                    endpointText = host.credentials.endpoint.displayText
                    editingEndpoint = true
                }
                Button("Unpair this iPhone", role: .destructive) {
                    host.unpair()
                    console.refreshClient()
                }
            }

            Section("Diagnostics") {
                Text(host.exportText())
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                ShareLink(item: host.exportText()) { Text("Share diagnostics") }
            }
        }
        .alert("The Mac's address", isPresented: $editingEndpoint) {
            TextField("https://…", text: $endpointText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let endpoint = DaemonEndpoint(text: endpointText) { host.setEndpoint(endpoint) }
            }
        }
    }

    private var reachabilityText: String {
        switch host.reachability {
        case .reachable: return "Reachable"
        case .unreachable: return "Not reachable"
        case .unauthorized: return "No longer paired"
        case .notPaired: return "Not paired"
        }
    }
}

// MARK: - History row

/// One dictation, with the two things the reference app puts on a history row: a way to
/// reuse the text, and a way to fix what the Mac misheard.
struct HistoryRow: View {
    let item: ConsoleClient.HistoryItem
    let console: ConsoleStore

    @State private var correcting = false
    @State private var wrong = ""
    @State private var correct = ""
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if item.failed {
                Label(item.errorCode ?? item.state, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            } else {
                Text(item.displayText).font(.body)
            }

            HStack(spacing: 10) {
                Text(item.date.formatted(date: .omitted, time: .shortened))
                Text(sourceLabel)
                if !item.deliveredPolished && !item.failed {
                    Text("not cleaned up").foregroundStyle(.orange)
                }
                Spacer()
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            if correcting {
                correctionForm
            }
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing) {
            Button("Delete", role: .destructive) {
                Task { _ = await console.deleteHistory(id: item.id) }
            }
        }
        .contextMenu {
            if !item.failed {
                Button("Copy") { UIPasteboard.general.string = item.displayText }
                Button("It misheard something") {
                    wrong = ""; correct = ""; saved = false
                    correcting = true
                }
            }
        }
    }

    /// Dictionary quick-learn, exactly as the web UI and phone page have it: one explicit
    /// tap, never silent watching of what he types (decision log §22).
    private var correctionForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("What it wrote", text: $wrong)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("What it should have written", text: $correct)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Button(saved ? "Saved" : "Save correction") {
                    Task {
                        if await console.quickLearn(historyID: item.id, wrong: wrong, correct: correct) {
                            saved = true
                            correcting = false
                        }
                    }
                }
                .disabled(wrong.isEmpty || correct.isEmpty)
                Button("Cancel") { correcting = false }
            }
            .font(.footnote)
            if let error = console.lastWriteError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .textFieldStyle(.roundedBorder)
        .font(.footnote)
    }

    private var sourceLabel: String {
        switch item.source {
        case "iphone_keyboard": return "keyboard"
        case "iphone_app": return "this app"
        case "mac": return "Mac"
        case "web": return "phone page"
        default: return item.source
        }
    }
}

// MARK: - Dictionary

struct DictionaryTab: View {
    let console: ConsoleStore
    @State private var wrong = ""
    @State private var correct = ""

    var body: some View {
        List {
            Section("Add a word") {
                TextField("What it hears", text: $wrong)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("What it should write", text: $correct)
                    .autocorrectionDisabled()
                Button("Add") {
                    Task {
                        if await console.addVocabulary(wrong: wrong, correct: correct) {
                            wrong = ""; correct = ""
                        }
                    }
                }
                .disabled(wrong.trimmed.isEmpty || correct.trimmed.isEmpty)
                if let error = console.lastWriteError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }

            ListStateSection(
                state: console.vocabularyState,
                isEmpty: console.vocabulary.isEmpty,
                emptyText: "No corrections yet. Add the names and words the Mac keeps getting wrong.",
                retry: { Task { await console.loadVocabulary() } }
            ) {
                Section("Corrections") {
                    ForEach(console.vocabulary) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.correct).font(.body)
                            Text("heard as “\(item.wrong)”")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) {
                                Task { _ = await console.deleteVocabulary(id: item.id) }
                            }
                        }
                    }
                }
            }
        }
        .task { if console.vocabularyState == .idle { await console.loadVocabulary() } }
        .refreshable { await console.loadVocabulary() }
    }
}

// MARK: - Snippets

struct SnippetsTab: View {
    let console: ConsoleStore
    @State private var trigger = ""
    @State private var expansion = ""

    var body: some View {
        List {
            Section {
                TextField("What you say", text: $trigger)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("What gets written", text: $expansion, axis: .vertical)
                    .lineLimit(2...6)
                Button("Add") {
                    Task {
                        if await console.addSnippet(trigger: trigger, expansion: expansion) {
                            trigger = ""; expansion = ""
                        }
                    }
                }
                .disabled(trigger.trimmed.isEmpty || expansion.trimmed.isEmpty)
                if let error = console.lastWriteError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("Add a snippet")
            } footer: {
                // The rule the daemon enforces, said before he hits it rather than after.
                Text("Snippets are put in after the cleanup, so the text is inserted exactly "
                     + "as you typed it here. A trigger cannot contain “new line” or “new paragraph”.")
            }

            ListStateSection(
                state: console.snippetsState,
                isEmpty: console.snippets.isEmpty,
                emptyText: "No snippets yet. Say a phrase, get a saved block of text.",
                retry: { Task { await console.loadSnippets() } }
            ) {
                Section("Snippets") {
                    ForEach(console.snippets) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.triggerPhrase).font(.body)
                            Text(item.expansion)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) {
                                Task { _ = await console.deleteSnippet(id: item.id) }
                            }
                        }
                    }
                }
            }
        }
        .task { if console.snippetsState == .idle { await console.loadSnippets() } }
        .refreshable { await console.loadSnippets() }
    }
}

// MARK: - Small shared pieces

/// Empty, loading and unreachable are three different things and must not look alike.
struct ListStateSection<Content: View>: View {
    let state: ConsoleStore.LoadState
    let isEmpty: Bool
    let emptyText: String
    let retry: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch state {
        case .loading where isEmpty:
            Section { ProgressView() }
        case .failed(let message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
                Button("Try again", action: retry)
            }
        default:
            if isEmpty {
                Section { Text(emptyText).font(.footnote).foregroundStyle(.secondary) }
            } else {
                content()
            }
        }
    }
}

struct CopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : "Copy") {
            UIPasteboard.general.string = text
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
#endif
