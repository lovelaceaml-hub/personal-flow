import AppKit
import PersonalFlowCore

/// The thin shell: it owns the OS objects, feeds events into `DictationStateMachine`, and
/// carries out the effects the machine returns. It contains no dictation rules of its own —
/// every decision worth arguing about lives in `PersonalFlowCore`, where `swift test` can
/// reach it.
///
/// AppKit rather than SwiftUI on purpose (docs/HANDOFF.md gotcha #2: a fixed-height SwiftUI
/// container silently truncated the Phase 0B diagnostics text to an ellipsis — a menu that
/// quietly hides the one line explaining a failure is worse than no menu).
@MainActor
final class AppController: NSObject, NSApplicationDelegate {

    private var machine = DictationStateMachine()
    private let store = RecordingStore.default()
    private let client = DictateClient()
    private let recorder = AudioRecorder()
    private let hotkeys = HotkeyManager()
    private let paster = Paster()
    private let notifier = Notifier()

    private var statusItem: NSStatusItem?
    private var permissionTimer: Timer?
    private var tapWindowWork: DispatchWorkItem?
    private var maxDurationWork: DispatchWorkItem?
    private var inFlight: Task<Void, Never>?
    /// What was frontmost when the recording started, so a mid-dictation app switch is
    /// visible in the log when a paste lands somewhere surprising.
    private var captureStartBundleID: String?
    private var loginItemMessage: String?

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = try? store.prepareDirectories()
        // Audio from dictations that never succeeded is kept just long enough to retry
        // (`failed_audio_ttl_hours` = 24), then swept, so nothing accumulates on disk.
        store.pruneOlderThan(hours: 24)

        buildStatusItem()
        notifier.requestAuthorization()

        // Deliberately NO microphone prompt here. Firing it at launch — right behind the
        // notifications prompt, from an agent app with no window that is not frontmost —
        // is how macOS ends up showing neither, recording nothing, and leaving the app
        // absent from System Settings with no way to switch it on (observed 2026-08-05).
        // The prompt now happens where the intent is explicit: the first dictation, or
        // clicking the Microphone line in the menu.

        hotkeys.onAction = { [weak self] action, now in
            self?.handle(action, at: now)
        }
        hotkeys.start()

        machine.handle(.permissionsChanged(Permissions.current(), at: now()))
        startPermissionPolling()
        refreshMenu()
        FlowLog.event("app.launched")
    }

    func applicationWillTerminate(_ notification: Notification) {
        recorder.discard()
        hotkeys.stop()
        permissionTimer?.invalidate()
    }

    private func now() -> Timestamp { ProcessInfo.processInfo.systemUptime }

    // MARK: - Input

    private func handle(_ action: HotkeyManager.Action, at timestamp: Timestamp) {
        switch action {
        case .dictateDown: send(.hotkeyDown(at: timestamp))
        case .dictateUp: send(.hotkeyUp(at: timestamp))
        case .cancel: send(.escPressed(at: timestamp))
        case .pasteLast: send(.pasteLastRequested(at: timestamp))
        }
    }

    private func send(_ event: DictationEvent) {
        apply(machine.handle(event))
    }

    /// Events produced WHILE applying effects are posted back through the main queue rather
    /// than re-entering the machine mid-loop, so the order of effects is always the order
    /// the machine emitted them.
    private func sendLater(_ event: DictationEvent) {
        DispatchQueue.main.async { [weak self] in self?.send(event) }
    }

    // MARK: - Effects

    private func apply(_ effects: [DictationEffect]) {
        for effect in effects {
            apply(effect)
        }
        refreshMenu()
    }

    private func apply(_ effect: DictationEffect) {
        switch effect {
        case .startRecording(let requestID):
            startRecording(requestID)

        case .armMaxDuration(let requestID, let deadline):
            maxDurationWork?.cancel()
            maxDurationWork = schedule(at: deadline) { [weak self] in
                self?.send(.maxDurationReached(requestID: requestID, at: self?.now() ?? deadline))
            }

        case .armTapWindow(let requestID, let deadline):
            tapWindowWork?.cancel()
            tapWindowWork = schedule(at: deadline) { [weak self] in
                self?.send(.tapWindowExpired(requestID: requestID, at: self?.now() ?? deadline))
            }

        case .modeEngaged(let requestID, let mode):
            FlowLog.event(mode == .handsFree ? "mode.hands_free" : "mode.hold", requestID: requestID)

        case .finalizeRecording(let requestID):
            finalizeRecording(requestID)

        case .submit(let requestID):
            submit(requestID)

        case .cancelInFlight(let requestID):
            inFlight?.cancel()
            inFlight = nil
            FlowLog.event("request.cancelled", requestID: requestID)

        case .deleteRecording(let requestID):
            recorder.discard()
            store.delete(requestID)

        case .paste(let requestID, let text, _):
            let decision = paster.deliver(
                text: text, requestID: requestID, startedInBundleID: captureStartBundleID
            )
            if case .copyOnly(let reason) = decision.action {
                switch reason {
                case .secureInputActive:
                    notifier.show("Password field detected, so nothing was pasted. Your text is on the clipboard — press ⌘V when you're ready.")
                case .noFrontmostApplication:
                    notifier.show("No app was in front, so your text is on the clipboard — press ⌘V where you want it.")
                }
            }

        case .presentError(let error):
            notifier.show("\(error.message) \(error.userAction)")
            FlowLog.failure("dictation.failed", code: error.code, requestID: error.requestID)

        case .notify(let message):
            notifier.show(message)
        }
    }

    private func schedule(at deadline: Timestamp, _ body: @escaping @MainActor () -> Void) -> DispatchWorkItem {
        let work = DispatchWorkItem { MainActor.assumeIsolated { body() } }
        let delay = max(0, deadline - now())
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        return work
    }

    private func startRecording(_ requestID: UUID) {
        // The natural moment to ask for the microphone: he just tried to dictate, so the
        // prompt explains itself. Asking at launch instead is what left the app with no
        // TCC record and no line in System Settings (2026-08-05).
        if Permissions.microphoneUndetermined() {
            Permissions.requestMicrophone { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.send(.permissionsChanged(Permissions.current(), at: self.now()))
                    self.refreshMenu()
                }
            }
        }

        captureStartBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        do {
            try store.prepareDirectories()
            try recorder.start(requestID: requestID, url: store.url(for: requestID))
        } catch {
            sendLater(.audioFailed(
                requestID: requestID,
                error: .audioCaptureFailed(
                    requestID: requestID,
                    detail: (error as? LocalizedError)?.errorDescription ?? "could not start"
                ),
                at: now()
            ))
        }
    }

    private func finalizeRecording(_ requestID: UUID) {
        tapWindowWork?.cancel()
        maxDurationWork?.cancel()
        switch recorder.stopAndFinalize() {
        case .success:
            // The wav is closed on disk. ONLY NOW may anything be POSTed.
            sendLater(.audioReady(requestID: requestID, at: now()))
        case .failure(let error):
            sendLater(.audioFailed(
                requestID: requestID,
                error: .audioCaptureFailed(
                    requestID: requestID,
                    detail: (error as? LocalizedError)?.errorDescription ?? "recording failed"
                ),
                at: now()
            ))
        }
    }

    private func submit(_ requestID: UUID) {
        let url = store.url(for: requestID)
        guard let audio = try? Data(contentsOf: url), !audio.isEmpty else {
            sendLater(.requestFailed(
                requestID: requestID,
                error: .audioCaptureFailed(requestID: requestID, detail: "the saved recording is missing"),
                at: now()
            ))
            return
        }
        FlowLog.measurement("request.submitted", requestID: requestID, value: audio.count)

        inFlight?.cancel()
        inFlight = Task { [client, weak self] in
            let outcome = await client.dictate(
                DictateRequest(requestID: requestID, audioURL: url), audio: audio
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                switch outcome {
                case .success(let response):
                    self?.send(.responseReceived(
                        requestID: requestID, response: response, at: ProcessInfo.processInfo.systemUptime
                    ))
                case .failure(let error):
                    self?.send(.requestFailed(
                        requestID: requestID, error: error, at: ProcessInfo.processInfo.systemUptime
                    ))
                }
            }
        }
    }

    // MARK: - Permissions

    /// Polling rather than a callback because macOS gives no notification when a TCC grant
    /// changes; the menu has to stop lying within a couple of seconds of Anthony flipping
    /// the switch in System Settings.
    private func startPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let current = Permissions.current()
                let changed = current != self.machine.permissions
                self.machine.handle(.permissionsChanged(current, at: self.now()))
                // Accessibility granted after launch: the event tap can finally be created.
                if current.accessibilityGranted && !self.hotkeys.isRunning {
                    self.hotkeys.start()
                }
                if changed { self.refreshMenu() }
            }
        }
    }

    // MARK: - Menu

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.behavior = []
        statusItem = item
        refreshMenu()
    }

    private func refreshMenu() {
        guard let statusItem else { return }
        let status = machine.menuStatus
        applyIcon(status, to: statusItem)
        statusItem.menu = makeMenu(for: status)
    }

    private func applyIcon(_ status: MenuStatus, to item: NSStatusItem) {
        let (symbol, fallback, description): (String, String, String) = {
            switch status {
            case .idle: return ("mic", "PF", "Personal Flow: idle")
            case .recording: return ("mic.fill", "REC", "Personal Flow: recording")
            case .working: return ("waveform", "…", "Personal Flow: transcribing")
            case .error: return ("exclamationmark.triangle.fill", "!", "Personal Flow: error")
            case .needsPermission: return ("lock.fill", "!", "Personal Flow: permission needed")
            }
        }()
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description) {
            image.isTemplate = true
            item.button?.image = image
            item.button?.title = ""
        } else {
            item.button?.image = nil
            item.button?.title = fallback
        }
        item.button?.toolTip = statusLine(status)
    }

    private func statusLine(_ status: MenuStatus) -> String {
        switch status {
        case .idle: return "Ready — hold Right ⌘ to dictate"
        case .recording(.hold): return "Recording — release Right ⌘ to send"
        case .recording(.handsFree): return "Recording hands-free — tap Right ⌘ to send"
        case .working: return "Transcribing…"
        case .error(let code): return "Something went wrong (\(code.rawValue))"
        case .needsPermission(.microphone): return "Microphone access needed"
        case .needsPermission(.accessibility): return "Accessibility access needed"
        }
    }

    private func makeMenu(for status: MenuStatus) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(disabledItem(statusLine(status)))
        if let message = notifier.lastMessage {
            menu.addItem(disabledItem(message))
        }
        if let loginItemMessage {
            menu.addItem(disabledItem(loginItemMessage))
        }
        menu.addItem(.separator())

        switch status {
        case .recording:
            menu.addItem(item("Stop Dictation and Send", #selector(stopFromMenu)))
        case .working:
            menu.addItem(disabledItem("Working…"))
        default:
            menu.addItem(item("Start Dictation (hands-free)", #selector(startFromMenu)))
        }

        let pasteLast = item("Paste Last Dictation  (double-tap Right ⌥)", #selector(pasteLastFromMenu))
        pasteLast.isEnabled = machine.lastDictation != nil
        menu.addItem(pasteLast)

        if case .error = status {
            if machine.retryableRequestID != nil {
                menu.addItem(item("Retry Last Dictation", #selector(retryFromMenu)))
            }
            menu.addItem(item("Dismiss This Message", #selector(dismissErrorFromMenu)))
        }

        menu.addItem(.separator())
        menu.addItem(item("Open History…", #selector(openHistory)))
        menu.addItem(.separator())

        // Explicit missing-permission state (PLAN.md guardrail): each line says what it is
        // and takes him straight to the pane that fixes it.
        let permissions = machine.permissions
        menu.addItem(disabledItem("Permissions"))
        let microphone = item(
            (permissions.microphoneGranted ? "✓ " : "✗ ")
                + "Microphone… (\(Permissions.microphoneStatusText()))",
            #selector(openMicrophoneSettings)
        )
        let accessibility = item(
            (permissions.accessibilityGranted ? "✓ " : "✗ ") + "Accessibility…", #selector(openAccessibilitySettings)
        )
        menu.addItem(microphone)
        menu.addItem(accessibility)

        menu.addItem(.separator())
        let login = item(
            "Start Personal Flow at Login (\(LoginItem.statusText))", #selector(toggleLoginItem)
        )
        login.state = LoginItem.isEnabled ? .on : .off
        login.isEnabled = LoginItem.isAvailable
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(item("Quit Personal Flow", #selector(quit)))
        return menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: "")
        menuItem.target = self
        menuItem.isEnabled = true
        return menuItem
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menuItem.isEnabled = false
        return menuItem
    }

    // MARK: - Menu actions

    /// There is no key to hold when starting from the menu, so a menu start is always the
    /// hands-free gesture — expressed as the tap-tap the machine already understands rather
    /// than as a second, untested way in.
    @objc private func startFromMenu() {
        let start = now()
        send(.hotkeyDown(at: start))
        send(.hotkeyUp(at: start + 0.01))
        send(.hotkeyDown(at: start + 0.02))
    }

    @objc private func stopFromMenu() {
        switch machine.state {
        case .recording(_, .handsFree, _):
            send(.hotkeyDown(at: now()))
        case .recording(_, .hold, _):
            // Opening the menu takes far longer than the hold threshold, so a real key-up
            // timestamp is unambiguously a hold.
            send(.hotkeyUp(at: now()))
        default:
            break
        }
    }

    @objc private func pasteLastFromMenu() { send(.pasteLastRequested(at: now())) }
    @objc private func retryFromMenu() { send(.retryRequested(at: now())) }

    @objc private func dismissErrorFromMenu() {
        notifier.clear()
        loginItemMessage = nil
        send(.clearErrorRequested(at: now()))
    }

    @objc private func openHistory() {
        NSWorkspace.shared.open(client.config.historyURL)
    }

    @objc private func openMicrophoneSettings() {
        if Permissions.microphoneUndetermined() {
            // Never asked yet: ask now, while he is looking at the menu he just clicked.
            Permissions.requestMicrophone { [weak self] granted in
                DispatchQueue.main.async {
                    self?.send(.permissionsChanged(Permissions.current(), at: self?.now() ?? 0))
                    self?.refreshMenu()
                    if !granted { Permissions.openMicrophoneSettings() }
                }
            }
        } else {
            // Already answered once, so only System Settings can change it. An app that has
            // been denied IS listed there; if it is somehow absent, the TCC record needs
            // clearing — the notification says how.
            Permissions.openMicrophoneSettings()
            notifier.microphoneNeedsReset()
        }
    }

    @objc private func openAccessibilitySettings() {
        Permissions.openAccessibilitySettings()
    }

    @objc private func toggleLoginItem() {
        loginItemMessage = LoginItem.setEnabled(!LoginItem.isEnabled)
        refreshMenu()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
