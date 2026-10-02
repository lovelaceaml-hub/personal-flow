import AppKit
import Foundation
import PersonalFlowCore

private struct SmokeCaptureStatus: Encodable {
    let ok: Bool
    let bytes: Int?
    let durationMS: Int?
    let file: String?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case ok, bytes, durationMS = "duration_ms", file, error
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ok, forKey: .ok)
        try container.encodeIfPresent(bytes, forKey: .bytes)
        try container.encodeIfPresent(durationMS, forKey: .durationMS)
        try container.encodeIfPresent(file, forKey: .file)
        try container.encodeIfPresent(error, forKey: .error)
    }
}

private struct StatusSnapshot: Encodable {
    let profile: String
    let bundleID: String
    let displayName: String
    let baseURL: String
    let stateRoot: String
    let sourceCommit: String
    let sourceDirty: String
    let triggerMode: String
    let armedOnce: Bool
    let loginItemStatus: String
    let microphone: String
    let accessibility: Bool
    let lastChord: String?
    let lastChordAt: String?
    let chordCount: Int
    let smokeCapture: SmokeCaptureStatus?
    let lastError: String?
    let pid: Int
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case profile
        case bundleID = "bundle_id"
        case displayName = "display_name"
        case baseURL = "base_url"
        case stateRoot = "state_root"
        case sourceCommit = "source_commit"
        case sourceDirty = "source_dirty"
        case triggerMode = "trigger_mode"
        case armedOnce = "armed_once"
        case loginItemStatus = "login_item_status"
        case microphone
        case accessibility
        case lastChord = "last_chord"
        case lastChordAt = "last_chord_at"
        case chordCount = "chord_count"
        case smokeCapture = "smoke_capture"
        case lastError = "last_error"
        case pid
        case updatedAt = "updated_at"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(profile, forKey: .profile)
        try container.encode(bundleID, forKey: .bundleID)
        try container.encode(displayName, forKey: .displayName)
        try container.encode(baseURL, forKey: .baseURL)
        try container.encode(stateRoot, forKey: .stateRoot)
        try container.encode(sourceCommit, forKey: .sourceCommit)
        try container.encode(sourceDirty, forKey: .sourceDirty)
        try container.encode(triggerMode, forKey: .triggerMode)
        try container.encode(armedOnce, forKey: .armedOnce)
        try container.encode(loginItemStatus, forKey: .loginItemStatus)
        try container.encode(microphone, forKey: .microphone)
        try container.encode(accessibility, forKey: .accessibility)
        try container.encode(lastChord, forKey: .lastChord)
        try container.encode(lastChordAt, forKey: .lastChordAt)
        try container.encode(chordCount, forKey: .chordCount)
        try container.encode(smokeCapture, forKey: .smokeCapture)
        try container.encodeIfPresent(lastError, forKey: .lastError)
        try container.encode(pid, forKey: .pid)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}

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

    private let profile: ClientProfile

    private var machine = DictationStateMachine()
    /// Phase 4. A separate machine, not more states in `machine` — see the type's own
    /// comment. `FlowGate` is what stops the two from ever running at once.
    private var commandMachine = CommandStateMachine()
    private let store: RecordingStore
    private let client: DictateClient
    private let commandClient: CommandClient
    private let recorder = AudioRecorder()
    private let hotkeys: HotkeyManager
    private let paster = Paster()
    private let notifier = Notifier()
    private let selectionReader = SelectionReader()
    private let pill = CommandPill()

    private var statusItem: NSStatusItem?
    private var permissionTimer: Timer?
    private var tapWindowWork: DispatchWorkItem?
    private var maxDurationWork: DispatchWorkItem?
    /// Command Mode's own backstop. Separate from the dictation one on purpose: a
    /// single shared field let whichever flow armed second cancel the other's cap.
    private var commandMaxDurationWork: DispatchWorkItem?
    private var holdTimerWork: DispatchWorkItem?
    private var inFlight: Task<Void, Never>?
    private var commandInFlight: Task<Void, Never>?
    /// What was frontmost when the recording started, so a mid-dictation app switch is
    /// visible in the log when a paste lands somewhere surprising.
    private var captureStartBundleID: String?
    /// Where the selection was read from, so a rewrite is never pasted into a different app.
    private var commandBundleID: String?
    private var loginItemMessage: String?
    private var triggerMode: TriggerMode
    private var armedOnce = false
    private var loginItemStatus = "notRegistered"
    private var lastChord: String?
    private var lastChordAt: Date?
    private var chordCount = 0
    private var smokeCapture: SmokeCaptureStatus?
    private var lastError: String?
    private var smokeWork: DispatchWorkItem?

    init(profile: ClientProfile) {
        self.profile = profile
        self.store = RecordingStore(root: profile.stateRoot)
        self.client = DictateClient(config: DictateClientConfig(baseURL: profile.baseURL))
        self.commandClient = CommandClient(config: .command(baseURL: profile.baseURL))
        self.triggerMode = profile.triggersEnabledByDefault ? .productionModifiers : .disabled
        self.hotkeys = HotkeyManager(mode: profile.triggersEnabledByDefault ? .productionModifiers : .disabled)
        super.init()
    }

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        consumeOneShotLaunchSettings()
        reconcileLoginItem()
        _ = try? store.prepareDirectories()
        if profile.isQualityParity {
            ensureStatusDirectories()
        }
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
        hotkeys.onChord = { [weak self] chord in
            self?.handleRecognizedChord(chord)
        }
        hotkeys.setMode(triggerMode)
        let started = hotkeys.start()
        if triggerMode == .reservedTestChords && !started {
            triggerMode = .disabled
            lastError = "event_tap_unavailable"
            hotkeys.setMode(.disabled)
            _ = hotkeys.start()
        }

        publishPermissions(shouldWriteStatus: false)
        startPermissionPolling()
        refreshMenu()
        writeStatus(event: "launch")
        FlowLog.event("app.launched")
        startSmokeCaptureIfRequested()
    }

    func applicationWillTerminate(_ notification: Notification) {
        smokeWork?.cancel()
        recorder.discard()
        hotkeys.stop()
        permissionTimer?.invalidate()
        selectionReader.cancel()
        pill.hide()
        writeStatus(event: "terminate")
    }

    private func now() -> Timestamp { ProcessInfo.processInfo.systemUptime }

    private func consumeOneShotLaunchSettings() {
        guard profile.isQualityParity else { return }
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "PFArmTestChordsOnce") {
            armedOnce = true
            triggerMode = .reservedTestChords
            defaults.removeObject(forKey: "PFArmTestChordsOnce")
            defaults.synchronize()
        }
    }

    private func reconcileLoginItem() {
        guard profile.isQualityParity else {
            loginItemStatus = LoginItem.statusCode
            return
        }

        if LoginItem.statusCode == "enabled" {
            loginItemStatus = LoginItem.unregisterAtQualityParityLaunch()
                ? "unregistered_at_launch"
                : LoginItem.statusCode
        } else {
            loginItemStatus = LoginItem.statusCode
        }
    }

    @discardableResult
    private func publishPermissions(shouldWriteStatus: Bool) -> Bool {
        let current = Permissions.current()
        let changed = current != machine.permissions || current != commandMachine.permissions
        machine.handle(.permissionsChanged(current, at: now()))
        commandMachine.handle(.permissionsChanged(current, at: now()))
        if changed && shouldWriteStatus {
            writeStatus(event: "permissions_changed")
        }
        return changed
    }

    private func handleRecognizedChord(_ event: ChordRecognizer.Event) {
        guard profile.isQualityParity else { return }
        switch event {
        case .dictateDown, .dictateUp:
            lastChord = "D"
        case .commandDown, .commandUp:
            lastChord = "E"
        case .pasteLast:
            lastChord = "V"
        }
        lastChordAt = Date()
        chordCount += 1
        DispatchQueue.main.async { [weak self] in
            self?.writeStatus(event: "chord")
        }
    }

    private func ensureStatusDirectories() {
        let fileManager = FileManager.default
        let logs = profile.stateRoot.appendingPathComponent("logs", isDirectory: true)
        do {
            try fileManager.createDirectory(
                at: profile.stateRoot, withIntermediateDirectories: true
            )
            try fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: 0o700)],
                ofItemAtPath: profile.stateRoot.path
            )
            try fileManager.createDirectory(at: logs, withIntermediateDirectories: true)
            try fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: 0o700)],
                ofItemAtPath: logs.path
            )
        } catch {
            // Status is diagnostic and must never prevent the dictation shell from starting.
        }
    }

    private func iso8601(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private func writeStatus(event: String) {
        guard profile.isQualityParity else { return }
        ensureStatusDirectories()
        let fileManager = FileManager.default
        let statusURL = profile.stateRoot.appendingPathComponent("status.json")
        let logURL = profile.stateRoot
            .appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("events.log")
        let snapshot = StatusSnapshot(
            profile: profile.name,
            bundleID: profile.bundleID,
            displayName: profile.displayName,
            baseURL: profile.baseURL.absoluteString,
            stateRoot: profile.stateRoot.path,
            sourceCommit: profile.sourceCommit,
            sourceDirty: profile.sourceDirty,
            triggerMode: triggerMode.rawValue,
            armedOnce: armedOnce,
            loginItemStatus: loginItemStatus,
            microphone: Permissions.microphoneStatusCode(),
            accessibility: Permissions.accessibilityGranted(),
            lastChord: lastChord,
            lastChordAt: lastChordAt.map(iso8601),
            chordCount: chordCount,
            smokeCapture: smokeCapture,
            lastError: lastError,
            pid: Int(ProcessInfo.processInfo.processIdentifier),
            updatedAt: iso8601()
        )

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: statusURL, options: [.atomic])
            try fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: 0o600)],
                ofItemAtPath: statusURL.path
            )

            if !fileManager.fileExists(atPath: logURL.path) {
                fileManager.createFile(
                    atPath: logURL.path,
                    contents: nil,
                    attributes: [.posixPermissions: NSNumber(value: 0o600)]
                )
            }
            let logHandle = try FileHandle(forWritingTo: logURL)
            try logHandle.seekToEnd()
            try logHandle.write(contentsOf: Data("\(iso8601()) \(event)\n".utf8))
            try logHandle.close()
            try fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: 0o600)],
                ofItemAtPath: logURL.path
            )
        } catch {
            // A diagnostic write must not take down the agent or change its user-visible flow.
        }
    }

    private func startSmokeCaptureIfRequested() {
        guard profile.isQualityParity else { return }
        let defaults = UserDefaults.standard
        let requested = defaults.bool(forKey: "PFSmokeCaptureOnLaunch")
        if requested {
            defaults.removeObject(forKey: "PFSmokeCaptureOnLaunch")
            defaults.synchronize()
        }
        guard requested else { return }

        let microphoneStatus = Permissions.microphoneStatusCode()
        guard microphoneStatus == "authorized" else {
            smokeCapture = SmokeCaptureStatus(
                ok: false, bytes: nil, durationMS: nil, file: nil,
                error: "microphone_\(microphoneStatus)"
            )
            writeStatus(event: "smoke")
            return
        }

        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = TimeZone(secondsFromGMT: 0)
        stamp.dateFormat = "yyyyMMdd'T'HHmmss.SSS'Z'"
        let url = profile.stateRoot
            .appendingPathComponent("recordings", isDirectory: true)
            .appendingPathComponent("smoke-\(stamp.string(from: Date())).wav")
        do {
            try store.prepareDirectories()
            try recorder.start(requestID: UUID(), url: url)
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.finishSmokeCapture(url: url)
                }
            }
            smokeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
        } catch {
            smokeCapture = SmokeCaptureStatus(
                ok: false, bytes: nil, durationMS: nil, file: nil, error: "capture_failed"
            )
            writeStatus(event: "smoke")
        }
    }

    private func finishSmokeCapture(url: URL) {
        smokeWork = nil
        switch recorder.stopAndFinalize() {
        case .success:
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let bytes = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            smokeCapture = SmokeCaptureStatus(
                ok: bytes > 0, bytes: bytes, durationMS: 2000, file: url.path,
                error: bytes > 0 ? nil : "empty_recording"
            )
        case .failure:
            smokeCapture = SmokeCaptureStatus(
                ok: false, bytes: nil, durationMS: nil, file: nil, error: "capture_failed"
            )
        }
        writeStatus(event: "smoke")
    }

    // MARK: - Input

    private func handle(_ action: HotkeyManager.Action, at timestamp: Timestamp) {
        switch action {
        case .dictateDown:
            // One microphone, one recorder. The gate is the only thing standing between
            // "hold Right ⌘ during a command" and two flows writing the same wav.
            guard FlowGate.mayStartDictation(commandBusy: commandMachine.isBusy) else {
                notifier.show(FlowGate.dictationBusyMessage)
                refreshMenu()
                return
            }
            send(.hotkeyDown(at: timestamp))
        case .dictateUp:
            send(.hotkeyUp(at: timestamp))
        case .cancel:
            // Esc cancels whichever flow is live; each machine ignores it when idle.
            send(.escPressed(at: timestamp))
            sendCommand(.escPressed(at: timestamp))
        case .pasteLast:
            send(.pasteLastRequested(at: timestamp))
            // The same physical press cannot also become a command hold.
            sendCommand(.pasteLastFired(at: timestamp))
        case .commandDown:
            guard FlowGate.mayStartCommand(dictationBusy: machine.isBusy) else {
                notifier.show(FlowGate.commandBusyMessage)
                refreshMenu()
                return
            }
            sendCommand(.keyDown(at: timestamp))
        case .commandUp:
            sendCommand(.keyUp(at: timestamp))
        }
    }

    private func send(_ event: DictationEvent) {
        apply(machine.handle(event))
    }

    private func sendCommand(_ event: CommandEvent) {
        applyCommand(commandMachine.handle(event))
    }

    private func sendCommandLater(_ event: CommandEvent) {
        DispatchQueue.main.async { [weak self] in self?.sendCommand(event) }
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
            // Named, not blanket: two flows share one recorder, and an unconditional
            // discard let one flow's cancel stop the other's live recording.
            recorder.discard(requestID: requestID)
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

    // MARK: - Command Mode effects (Phase 4)

    private func applyCommand(_ effects: [CommandEffect]) {
        for effect in effects {
            applyCommand(effect)
        }
        refreshMenu()
    }

    private func applyCommand(_ effect: CommandEffect) {
        switch effect {
        case .armHoldTimer(let deadline):
            holdTimerWork?.cancel()
            holdTimerWork = schedule(at: deadline) { [weak self] in
                guard let self else { return }
                // The gate is re-checked HERE, not only when the key went down. A press is
                // deliberately not "busy" while it might still turn out to be a tap, so
                // Anthony can start a dictation inside that quarter-second — and this is
                // the moment Command Mode would otherwise take the one microphone out from
                // under it (found by review, 2026-08-06).
                guard FlowGate.mayStartCommand(dictationBusy: self.machine.isBusy) else {
                    self.notifier.show(FlowGate.commandBusyMessage)
                    self.sendCommand(.escPressed(at: self.now()))
                    return
                }
                self.sendCommand(.holdElapsed(at: self.now()))
            }

        case .cancelHoldTimer:
            holdTimerWork?.cancel()
            holdTimerWork = nil

        case .captureSelection(let requestID):
            commandBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            // Collapse the two pasteboard writers into a sequence before reading. If a
            // dictation's restore is still pending, the ⌘C fallback would otherwise
            // snapshot OUR text and hand that back as his clipboard.
            paster.settlePendingRestore(requestID: requestID)
            selectionReader.read { [weak self] outcome, source in
                guard let self else { return }
                // Two literal names rather than one interpolated one: `FlowLog` takes a
                // `StaticString` precisely so nothing user-shaped can reach the log.
                switch source {
                case .accessibility: FlowLog.event("command.selection_ax", requestID: requestID)
                case .copyFallback: FlowLog.event("command.selection_copy", requestID: requestID)
                case nil: break
                }
                self.sendCommand(
                    .selectionCaptured(requestID: requestID, outcome: outcome, at: self.now())
                )
            }

        case .rememberOriginal(let requestID, let selection):
            // The machine and the shell must not be able to disagree about what is
            // recoverable, so the machine is told the moment the shell has it.
            commandMachine.remember(requestID: requestID, selection: selection)
            FlowLog.measurement(
                "command.selection_captured", requestID: requestID, value: selection.count
            )

        case .startRecording(let requestID):
            startCommandRecording(requestID)

        case .armMaxDuration(let requestID, let deadline):
            commandMaxDurationWork?.cancel()
            commandMaxDurationWork = schedule(at: deadline) { [weak self] in
                self?.sendCommand(
                    .maxDurationReached(requestID: requestID, at: self?.now() ?? deadline)
                )
            }

        case .showPill(let state):
            pill.show(state)

        case .hidePill:
            pill.hide()
            selectionReader.cancel()

        case .finalizeRecording(let requestID):
            commandMaxDurationWork?.cancel()
            switch recorder.stopAndFinalize() {
            case .success:
                sendCommandLater(.audioReady(requestID: requestID, at: now()))
            case .failure(let error):
                sendCommandLater(.audioFailed(
                    requestID: requestID,
                    error: .audioCaptureFailed(
                        requestID: requestID,
                        detail: (error as? LocalizedError)?.errorDescription ?? "recording failed"
                    ),
                    at: now()
                ))
            }

        case .submit(let requestID, let selection):
            submitCommand(requestID, selection: selection)

        case .cancelInFlight(let requestID):
            commandInFlight?.cancel()
            commandInFlight = nil
            FlowLog.event("command.cancelled", requestID: requestID)
            // Tell the daemon too. Dropping the connection only stops us listening; the
            // rewrite would otherwise finish and be recorded as having replaced his text.
            Task { [commandClient] in await commandClient.cancel(requestID: requestID) }

        case .deleteRecording(let requestID):
            recorder.discard(requestID: requestID)
            store.delete(requestID)

        case .pasteReplacement(let requestID, let text):
            let action = paster.replaceSelection(
                text: text,
                requestID: requestID,
                capturedInBundleID: commandBundleID,
                // Read again, right now. Same app is not the same SELECTION: a command
                // takes seconds, and highlighting something else while it works is
                // ordinary. That other text is recorded nowhere, so replacing it would be
                // the one unrecoverable outcome this feature has.
                selectionNow: selectionReader.currentAccessibilitySelection(),
                selectionAtCapture: commandMachine.lastReplaced?.text
            )
            commandBundleID = nil
            if case .copyOnly(let refusal) = action {
                notifier.show(SelectionCapturePolicy.message(for: refusal))
            }

        case .copyToClipboard(let text, let message):
            paster.copyOnly(text: text)
            notifier.show(message)

        case .presentError(let error):
            notifier.show("\(error.message) \(error.userAction)")
            FlowLog.failure("command.failed", code: error.code, requestID: error.requestID)

        case .notify(let message):
            notifier.show(message)
        }
    }

    private func startCommandRecording(_ requestID: UUID) {
        if Permissions.microphoneUndetermined() {
            Permissions.requestMicrophone { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.publishPermissions(shouldWriteStatus: true)
                    self.refreshMenu()
                }
            }
        }
        do {
            try store.prepareDirectories()
            try recorder.start(requestID: requestID, url: store.url(for: requestID))
        } catch {
            sendCommandLater(.audioFailed(
                requestID: requestID,
                error: .audioCaptureFailed(
                    requestID: requestID,
                    detail: (error as? LocalizedError)?.errorDescription ?? "could not start"
                ),
                at: now()
            ))
        }
    }

    private func submitCommand(_ requestID: UUID, selection: String) {
        let url = store.url(for: requestID)
        guard let audio = try? Data(contentsOf: url), !audio.isEmpty else {
            sendCommandLater(.requestFailed(
                requestID: requestID,
                error: .audioCaptureFailed(
                    requestID: requestID, detail: "the saved recording is missing"
                ),
                at: now()
            ))
            return
        }
        FlowLog.measurement("command.submitted", requestID: requestID, value: audio.count)

        commandInFlight?.cancel()
        commandInFlight = Task { [commandClient, weak self] in
            let outcome = await commandClient.run(
                CommandRequest(requestID: requestID, audioURL: url, selectionText: selection),
                audio: audio
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                switch outcome {
                case .success(let response):
                    self?.sendCommand(.responseReceived(
                        requestID: requestID, response: response,
                        at: ProcessInfo.processInfo.systemUptime
                    ))
                case .failure(let error):
                    self?.sendCommand(.requestFailed(
                        requestID: requestID, error: error,
                        at: ProcessInfo.processInfo.systemUptime
                    ))
                }
            }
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
                    self.publishPermissions(shouldWriteStatus: true)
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
                let changed = self.publishPermissions(shouldWriteStatus: true)
                // Accessibility granted after launch: the event tap can finally be created.
                if current.accessibilityGranted && !self.hotkeys.isRunning {
                    if self.hotkeys.start() && self.triggerMode == .reservedTestChords {
                        self.lastError = nil
                    }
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
        let status = effectiveStatus
        applyIcon(status, to: statusItem)
        statusItem.menu = makeMenu(for: status)
    }

    /// What the menu bar shows, across BOTH flows.
    ///
    /// A live Command Mode wins: it is the thing that is happening, and the dictation
    /// machine is idle by construction while it runs (`FlowGate`). A Command Mode error
    /// only surfaces here when dictation has nothing more urgent to say, so a failed
    /// rewrite can never hide a missing permission.
    private var effectiveStatus: MenuStatus {
        let dictation = machine.menuStatus
        if case .needsPermission = dictation { return dictation }
        switch commandMachine.state {
        case .capturing, .recording:
            return .recording(.handsFree)
        case .finalizing, .sending:
            return .working
        case .error(let error):
            if case .idle = dictation { return .error(error.code) }
            return dictation
        case .idle, .pending:
            return dictation
        }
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
        var hasImage = false
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description) {
            image.isTemplate = true
            item.button?.image = image
            hasImage = true
        } else {
            item.button?.image = nil
        }
        item.button?.title = profile.isQualityParity || !hasImage
            ? profile.menuBarPrefix + fallback
            : ""
        item.button?.toolTip = statusLine(status)
    }

    private func statusLine(_ status: MenuStatus) -> String {
        // Command Mode borrows the dictation icons, but never its words: "tap Right ⌘ to
        // send" during a command would be a straightforwardly false instruction.
        switch commandMachine.state {
        case .capturing: return "Command Mode — reading the selection"
        case .recording: return "Command Mode — say what to do (release Right ⌥ to send)"
        case .finalizing, .sending: return "Command Mode — rewriting…"
        case .idle, .pending, .error: break
        }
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

        // Command Mode borrows the dictation icons, so the ACTION has to be chosen from the
        // command machine, not from the icon. "Stop Dictation and Send" during a command
        // switched on `machine.state`, found `.idle`, and did nothing at all — a dead
        // control on the one surface whose job is to be honest (found by review).
        if commandMachine.isBusy {
            menu.addItem(item("Cancel Command Mode  (or press Esc)", #selector(cancelCommandFromMenu)))
        } else {
            switch status {
            case .recording:
                menu.addItem(item("Stop Dictation and Send", #selector(stopFromMenu)))
            case .working:
                menu.addItem(disabledItem("Working…"))
            default:
                menu.addItem(item("Start Dictation (hands-free)", #selector(startFromMenu)))
            }
        }

        let pasteLast = item("Paste Last Dictation  (double-tap Right ⌥)", #selector(pasteLastFromMenu))
        pasteLast.isEnabled = machine.lastDictation != nil
        menu.addItem(pasteLast)

        menu.addItem(disabledItem("Command Mode: hold Right ⌥, say what to do"))
        // The recovery path for a rewrite he did not want. It COPIES rather than pastes:
        // ⌘Z in the app he is typing in is the real undo and already works, because the
        // rewrite arrived as an ordinary paste. A second synthesised paste into a document
        // that has moved on is how one bad rewrite becomes two bad edits.
        let restore = item(
            "Copy the Text Command Mode Replaced", #selector(copyReplacedFromMenu)
        )
        restore.isEnabled = commandMachine.lastReplaced != nil
        menu.addItem(restore)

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
        if profile.isQualityParity {
            let testChords = item(
                "Test chords ⌃⌥⌘ D/E/V: \(triggerMode == .reservedTestChords ? "ON" : "OFF")",
                #selector(toggleTestChords)
            )
            menu.addItem(testChords)
            menu.addItem(disabledItem("Login item: disabled (quality-parity build)"))
        } else {
            let login = item(
                "Start Personal Flow at Login (\(LoginItem.statusText))", #selector(toggleLoginItem)
            )
            login.state = LoginItem.isEnabled ? .on : .off
            login.isEnabled = LoginItem.isAvailable
            menu.addItem(login)
        }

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

    @objc private func cancelCommandFromMenu() { sendCommand(.escPressed(at: now())) }

    @objc private func copyReplacedFromMenu() {
        applyCommand(commandMachine.copyReplacedEffects())
    }

    @objc private func dismissErrorFromMenu() {
        notifier.clear()
        loginItemMessage = nil
        send(.clearErrorRequested(at: now()))
        sendCommand(.clearErrorRequested(at: now()))
    }

    @objc private func openHistory() {
        NSWorkspace.shared.open(client.config.historyURL)
    }

    @objc private func openMicrophoneSettings() {
        if Permissions.microphoneUndetermined() {
            // Never asked yet: ask now, while he is looking at the menu he just clicked.
            Permissions.requestMicrophone { [weak self] granted in
                DispatchQueue.main.async {
                    self?.publishPermissions(shouldWriteStatus: true)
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

    @objc private func toggleTestChords() {
        guard profile.isQualityParity else { return }
        let next: TriggerMode = triggerMode == .reservedTestChords ? .disabled : .reservedTestChords
        hotkeys.setMode(next)
        let started = hotkeys.start()
        if next == .reservedTestChords && !started {
            triggerMode = .disabled
            lastError = "event_tap_unavailable"
            hotkeys.setMode(.disabled)
            _ = hotkeys.start()
        } else {
            triggerMode = next
            lastError = nil
        }
        writeStatus(event: "trigger_mode_changed")
        refreshMenu()
    }

    @objc private func toggleLoginItem() {
        guard profile.loginItemAllowed else { return }
        loginItemMessage = LoginItem.setEnabled(!LoginItem.isEnabled)
        loginItemStatus = LoginItem.statusCode
        refreshMenu()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
