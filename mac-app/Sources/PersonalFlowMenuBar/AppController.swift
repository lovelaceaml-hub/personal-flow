import AppKit
import Carbon.HIToolbox
import PersonalFlowContracts
import PersonalFlowCore

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var machine = DictationStateMachine()
    private var commandMachine = CommandStateMachine()
    private let store = RecordingStore.default()
    private let database: FlowDatabase
    private let vault = KeychainVault()
    private let coordinator: DictationCoordinator
    private let recorder = AudioRecorder()
    private let hotkeys: HotkeyManager
    private let paster = Paster()
    private let notifier = Notifier()
    private let selectionReader = SelectionReader()
    private let pill = FlowBarPill()
    private let soundCues = SoundCuePlayer()
    private let editWatcher = EditLearnWatcher()
    private let quickText = QuickTextExpander()
    private let transformShortcut = TransformShortcut()
    private let transformPanel = TransformReviewPanel()
    private var transformTask: Task<Void, Never>?
    private var transformSession: UUID?
    private var transformFocus: TransformFocus?
    private var transformOriginal: String?
    private var transformResult: String?
    private let hubModel: HubModel
    private let hubWindow: HubWindowController
    private let meetingArchive: MeetingArchive
    private let meetingCapture: MeetingCaptureService
    private var manualToneOverrideID: String?

    private var statusItem: NSStatusItem?
    private var permissionTimer: Timer?
    private var pillMeterTimer: Timer?
    private var tapWindowWork: Task<Void, Never>?
    private var maxDurationWork: Task<Void, Never>?
    private var commandMaxDurationWork: Task<Void, Never>?
    private var holdTimerWork: Task<Void, Never>?
    private var inFlight: Task<Void, Never>?
    private var commandInFlight: Task<Void, Never>?
    private var activeStreamer: (any RealtimeTranscriptionStreamer)?
    private var activeCommandStreamer: (any RealtimeTranscriptionStreamer)?

    private var captureStartTime: Date?
    private var recordedDurationMS = 0
    private var captureContext = FieldContext()
    private var captureSaveToNotes = false
    private var captureStartBundleID: String?
    private var lastMeterSecond = -1
    private var cachedToneName = "Smart Auto"
    private var cachedMicRouteName = "Default Microphone"
    private var commandBundleID: String?
    private var commandStartTime: Date?
    private var commandSelectionPreview = ""
    private var capturedCommandSelection: String?
    private var loginItemMessage: String?

    init(database db: FlowDatabase) {
        self.database = db
        self.coordinator = DictationCoordinator(database: db, vault: vault)
        let savedBindings: HotkeyBindings = {
            if let raw = db.getSetting("hotkey_bindings"),
               let data = raw.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(HotkeyBindings.self, from: data) {
                return decoded
            }
            return .default
        }()
        self.hotkeys = HotkeyManager(bindings: savedBindings)
        let archive = MeetingArchive.local()
        self.meetingArchive = archive
        self.meetingCapture = MeetingCaptureService(archive: archive, coordinator: coordinator)
        self.hubModel = HubModel(coordinator: coordinator)
        self.hubWindow = HubWindowController(model: hubModel)
        super.init()
    }

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = try? store.prepareDirectories()
        importPendingKeysIfPresent()
        try? database.runRetentionSweep(audioDays: 14, historyDays: 30)
        soundCues.isEnabled = database.getSettingBool("sound_cues_enabled", default: true)
        hubModel.meetingArchive = meetingArchive
        hubModel.meetingCapture = meetingCapture
        meetingCapture.canStart = { [weak self] in
            guard let self else { return false }
            return !self.hubModel.checkingMicrophone && !self.machine.isBusy && !self.commandMachine.isBusy
                && !self.recorder.isRecording && self.transformSession == nil
        }
        meetingCapture.refreshRecovery()
        MeetingCalendarAlerts.shared.start()
        hubModel.onTransformShortcutChange = { [weak self] preference in
            self?.changeTransformShortcut(preference)
        }

        buildStatusItem()
        notifier.requestAuthorization()

        pill.onStop = { [weak self] in
            guard let self else { return }
            self.send(.stopRequested(at: self.now()))
        }
        pill.onCancel = { [weak self] in
            guard let self else { return }
            if self.transformSession != nil {
                self.cancelTransform()
                return
            }
            self.send(.escPressed(at: self.now()))
            self.sendCommand(.escPressed(at: self.now()))
        }
        pill.onRunTransform = { [weak self] spec in
            self?.runSavedTransformFromPill(spec)
        }

        hubModel.onBindingsChanged = { [weak self] newBindings in
            self?.hotkeys.updateBindings(newBindings)
            self?.refreshStatusIcon()
        }
        hubModel.onTogglePause = { [weak self] paused in
            self?.setHotkeysPaused(paused)
        }
        hubModel.canCheckMicrophone = { [weak self] in
            guard let self else { return false }
            return !self.machine.isBusy && !self.commandMachine.isBusy
                && !self.recorder.isRecording && !self.meetingCapture.isBusy
        }
        hubModel.onRecordQuickNote = { [weak self] in
            self?.startQuickNoteDictation()
        }

        hotkeys.onPointerDown = { [weak self] in self?.quickText.cancelPending() }
        hotkeys.onTypingBoundary = { [weak self] boundary in
            guard let self else { return }
            guard !self.machine.isBusy, !self.commandMachine.isBusy, self.transformSession == nil,
                  !self.meetingCapture.isBusy else { self.quickText.stop(); return }
            self.quickText.keyDown(isBoundary: boundary, database: self.database)
        }
        hotkeys.onAction = { [weak self] action, now in
            self?.handle(action, at: now)
        }
        hotkeys.start()
        transformShortcut.onInvoke = { [weak self] in
            guard let self, !self.hotkeys.isPaused else { return }
            self.beginTransform()
        }
        transformPanel.onChoose = { [weak self] spec in self?.runTransform(spec) }
        transformPanel.onCancel = { [weak self] in self?.cancelTransform() }
        transformPanel.onApply = { [weak self] in self?.applyTransform() }
        let savedShortcut = UserDefaults.standard.string(forKey: "selection_transform_shortcut")
            .flatMap(TransformShortcutPreference.init(rawValue:)) ?? .disabled
        hubModel.transformShortcut = savedShortcut
        updateTransformShortcutRegistration()

        let perms = Permissions.current()
        machine.handle(.permissionsChanged(perms, at: now()))
        commandMachine.handle(.permissionsChanged(perms, at: now()))
        if Permissions.microphoneUndetermined() {
            Permissions.requestMicrophone { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    var updated = Permissions.current()
                    updated.microphoneGranted = granted
                    self.send(.permissionsChanged(updated, at: self.now()))
                    self.sendCommand(.permissionsChanged(updated, at: self.now()))
                    self.refreshStatusIcon()
                }
            }
        }
        if !perms.accessibilityGranted {
            Permissions.promptAccessibility()
        }
        if let missing = perms.missing {
            let msg = missing == .microphone
                ? "Grant Microphone access to dictate"
                : "Grant Accessibility access to use Fn"
            pill.showToast(msg, actionTitle: "Open Settings", isError: true, duration: 6.0) { [weak self] in
                self?.openPermissionSettings()
            }
        }
        startPermissionPolling()
        refreshStatusIcon()
        FlowLog.event("app.launched")
        if perms.canDictate && hotkeys.isRunning { FlowLog.event("hotkey.ready") }
        if hubModel.config.hasAnyTranscriptionKey { FlowLog.event("transcription.configured") }

        if hubModel.config.hasSyncConfig {
            Task { await hubModel.syncNow() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        hubWindow.show()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        recorder.discard()
        quickText.stop()
        hotkeys.stop()
        transformShortcut.stop()
        cancelTransform()
        permissionTimer?.invalidate()
        pillMeterTimer?.invalidate()
        selectionReader.cancel()
        pill.hide()
        // Leave the main database file complete, so a plain copy of it holds all history.
        database.checkpointWAL(truncate: true)
    }

    private func now() -> Timestamp { ProcessInfo.processInfo.systemUptime }

    // MARK: - Input

    private func handle(_ action: HotkeyManager.Action, at timestamp: Timestamp) {
        guard !meetingCapture.isBusy else { return }
        if transformSession != nil { cancelTransform() }
        guard !hubModel.checkingMicrophone else { return }
        switch action {
        case .dictateDown:
            soundCues.isEnabled = database.getSettingBool("sound_cues_enabled", default: true)
            if let missing = machine.permissions.missing {
                let msg = missing == .microphone
                    ? "Grant Microphone access to dictate"
                    : "Grant Accessibility access to use Fn"
                pill.showToast(msg, actionTitle: "Open Settings", isError: true, duration: 5.0) { [weak self] in
                    self?.openPermissionSettings()
                }
                return
            }
            guard FlowGate.mayStartDictation(commandBusy: commandMachine.isBusy) else {
                notifier.show(FlowGate.dictationBusyMessage)
                refreshStatusIcon()
                return
            }
            if !machine.isBusy { captureSaveToNotes = false }
            send(.hotkeyDown(at: timestamp))
        case .dictateUp:
            send(.hotkeyUp(at: timestamp))
        case .dictateChord:
            send(.triggerUsedInShortcut)
        case .cancel:
            send(.escPressed(at: timestamp))
            sendCommand(.escPressed(at: timestamp))
        case .pasteLast:
            send(.pasteLastRequested(at: timestamp))
            sendCommand(.pasteLastFired(at: timestamp))
        case .commandDown:
            guard FlowGate.mayStartCommand(dictationBusy: machine.isBusy) else {
                notifier.show(FlowGate.commandBusyMessage)
                refreshStatusIcon()
                return
            }
            sendCommand(.keyDown(at: timestamp))
        case .commandUp:
            sendCommand(.keyUp(at: timestamp))
        case .commandChord:
            sendCommand(.triggerUsedInShortcut)
        }
    }

    private func importPendingKeysIfPresent() {
        let url = RecordingStore.defaultRoot().appendingPathComponent("pending-keys.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        struct PendingKeys: Decodable {
            let groqKey: String?
            let deepgramKey: String?
        }
        // Never leave a plaintext credential file behind after an import attempt.
        defer {
            do { try FileManager.default.removeItem(at: url) }
            catch { hubModel.statusBanner = "Couldn’t remove the temporary setup file. Check file permissions." }
        }
        guard let data = try? Data(contentsOf: url),
              let pending = try? JSONDecoder().decode(PendingKeys.self, from: data) else {
            return
        }
        // A failed Keychain read must not overwrite a previously configured account.
        guard var cfg = try? coordinator.vault.loadConfigOrThrow() else {
            hubModel.statusBanner = "Couldn’t read Keychain. Check access and enter your keys in Settings."
            return
        }
        var changed = false
        if let g = pending.groqKey?.trimmingCharacters(in: .whitespacesAndNewlines), !g.isEmpty {
            cfg.groqKey = g
            cfg.groqTurboEnabled = true
            changed = true
        }
        if let d = pending.deepgramKey?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
            cfg.deepgramKey = d
            changed = true
        }
        if changed {
            do {
                try coordinator.vault.saveConfig(cfg)
                hubModel.config = cfg
            } catch {
                hubModel.statusBanner = "Couldn’t save keys. Check Keychain access and enter your keys in Settings."
            }
        }
    }

    private func startQuickNoteDictation() {
        guard !meetingCapture.isBusy else {
            pill.showToast("Finish the meeting recording first.", isError: true)
            return
        }
        guard !hubModel.checkingMicrophone, !machine.isBusy, !commandMachine.isBusy else { return }
        captureSaveToNotes = true
        send(.quickNoteRequested(at: now()))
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

    private func sendLater(_ event: DictationEvent) {
        DispatchQueue.main.async { [weak self] in self?.send(event) }
    }

    // MARK: - Dictation Effects

    private func apply(_ effects: [DictationEffect]) {
        for effect in effects {
            apply(effect)
        }
        refreshStatusIcon()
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

        case .modeEngaged(_, let mode):
            updateRecordingPill(isHandsFree: mode == .handsFree)

        case .finalizeRecording(let requestID):
            tapWindowWork?.cancel()
            maxDurationWork?.cancel()
            stopPillMeter()
            soundCues.play(.stop)
            pill.showProcessing("Transcribing…")
            finalizeRecording(requestID)

        case .submit(let requestID):
            submit(requestID)

        case .cancelInFlight:
            inFlight?.cancel()
            inFlight = nil
            activeStreamer?.cancel()
            activeStreamer = nil
            captureSaveToNotes = false
            pill.hide()

        case .deleteRecording(let requestID):
            if machine.currentRequestID == nil {
                tapWindowWork?.cancel()
                maxDurationWork?.cancel()
                stopPillMeter()
                pill.hide()
            }
            activeStreamer?.cancel()
            activeStreamer = nil
            captureSaveToNotes = false
            recorder.discard(requestID: requestID)
            store.delete(requestID)

        case .paste(let requestID, let text, let polished):
            let shouldSaveNote = captureSaveToNotes || !captureContext.isEditableField
            captureSaveToNotes = false
            if shouldSaveNote {
                paster.copyOnly(text: text)
                pill.showToast("Saved to Quick Notes & Copied", actionTitle: "Open") { [weak self] in
                    self?.hubModel.selectedSection = .notes
                    self?.hubWindow.show()
                }
            } else {
                let decision = paster.deliver(text: text, requestID: requestID, startedInBundleID: captureStartBundleID)
                if case .copyOnly(let reason) = decision.action {
                    let msg = reason == .secureInputActive
                        ? "Secure Input is on. Copied for manual paste."
                        : "Copied to clipboard."
                    notifier.show(msg)
                    pill.showToast(msg, isError: reason == .secureInputActive, duration: 4)
                } else {
                    soundCues.play(.pasted)
                    pill.hide()
                    watchPasteForVocabulary(pastedText: text)
                }
            }
            _ = polished

        case .replaceWithRaw(let requestID, let rawText, _):
            Task { @MainActor [weak self] in
                guard let self, let result = await self.paster.backtrackWithRaw(
                    rawText: rawText, requestID: requestID
                ) else { return }
                if result == .undoAndPasteRaw {
                    self.pill.showToast("Switched to Raw", duration: 1.6)
                } else {
                    self.pill.showToast("Raw copied. Press ⌘V to use it.", duration: 2.4)
                }
            }

        case .presentError(let error):
            stopPillMeter()
            if !error.retryable { captureSaveToNotes = false }
            notifier.show(error.message)
            pill.showToast(error.message, actionTitle: error.retryable ? "Retry" : nil, isError: true, duration: 4.0) { [weak self] in
                guard let self else { return }
                self.send(.retryRequested(at: self.now()))
            }

        case .notify(let message):
            notifier.show(message)
        }
    }

    private func startRecording(_ requestID: UUID) {
        editWatcher.cancel()
        if Permissions.microphoneUndetermined() {
            Permissions.requestMicrophone { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    var perms = Permissions.current()
                    perms.microphoneGranted = granted
                    self.send(.permissionsChanged(perms, at: self.now()))
                }
            }
        }
        let contextEnabled = database.getSettingBool("context_awareness_enabled", default: true)
        captureContext = AXContextReader.captureContext(enabled: contextEnabled)
        captureStartBundleID = captureContext.bundleID.isEmpty ? nil : captureContext.bundleID
        captureStartTime = Date()
        recordedDurationMS = 0
        cachedMicRouteName = recorder.currentRouteName
        refreshCaptureTone()
        pill.updateLiveTranscript("")

        let streamer = coordinator.startStreamingSession(context: captureContext) { [weak self] partial in
            Task { @MainActor in
                guard let self, self.machine.currentRequestID == requestID, self.activeStreamer != nil else { return }
                self.pill.updateLiveTranscript(partial)
            }
        }
        activeStreamer = streamer

        do {
            try recorder.start(requestID: requestID, url: store.url(for: requestID)) { pcmChunk in
                streamer?.enqueuePCM16_16kHz(pcmChunk)
            }
            startPillMeter(isCommand: false)
            updateRecordingPill(isHandsFree: false)
            soundCues.play(.start)
        } catch {
            activeStreamer?.cancel()
            activeStreamer = nil
            stopPillMeter()
            pill.hide()
            sendLater(.audioFailed(requestID: requestID, error: DictationError(code: .microphoneDenied, message: error.localizedDescription, requestID: requestID, retryable: false, userAction: ""), at: now()))
        }
    }

    private func finalizeRecording(_ requestID: UUID) {
        switch recorder.stopAndFinalize() {
        case .success(let session):
            guard session.requestID == requestID else { return }
            recordedDurationMS = max(200, Int(Date().timeIntervalSince(captureStartTime ?? Date()) * 1000))
            sendLater(.audioReady(requestID: requestID, at: now()))
        case .failure(let error):
            sendLater(.audioFailed(requestID: requestID, error: DictationError(code: .audioCorrupt, message: error.localizedDescription, requestID: requestID, retryable: false, userAction: ""), at: now()))
        }
    }

    private func submit(_ requestID: UUID) {
        inFlight?.cancel()
        let audioURL = store.url(for: requestID)
        let durationMS = recordedDurationMS
        let context = captureContext
        let saveToNotes = captureSaveToNotes || !context.isEditableField
        let streamer = activeStreamer
        activeStreamer = nil

        let toneOverride = manualToneOverrideID

        inFlight = Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await coordinator.processRecording(
                    requestID: requestID.uuidString.lowercased(),
                    audioURL: audioURL,
                    source: .macDictation,
                    durationMS: max(200, durationMS),
                    context: context,
                    toneOverrideID: toneOverride,
                    saveToNotes: saveToNotes,
                    activeStreamer: streamer
                )
                if let recording = res.item.audioRelPath {
                    self.store.removeCaptureCopy(
                        requestID, persistedAt: self.database.recordingsDirectory.appendingPathComponent(recording)
                    )
                }
                let response = PersonalFlowCore.DictateResponse(
                    requestID: requestID,
                    text: res.text,
                    rawText: res.rawText,
                    polished: res.polished
                )
                guard !Task.isCancelled else { return }
                self.send(.responseReceived(requestID: requestID, response: response, at: self.now()))
                self.hubModel.reloadHistory()
            } catch is CancellationError {
                guard !Task.isCancelled else { return }
                let error = DictationError(code: .cancelled, message: "Dictation was cancelled.",
                                           requestID: requestID, retryable: false, userAction: "")
                self.send(.requestFailed(requestID: requestID, error: error, at: self.now()))
            } catch {
                guard !Task.isCancelled else { return }
                self.hubModel.reloadHistory()
                let failure = DictationError.processingFailure(error, requestID: requestID)
                self.send(.requestFailed(requestID: requestID, error: failure, at: self.now()))
            }
        }
    }

    // MARK: - Command Mode Effects

    private func applyCommand(_ effects: [CommandEffect]) {
        for effect in effects {
            applyCommand(effect)
        }
        refreshStatusIcon()
    }

    private func applyCommand(_ effect: CommandEffect) {
        switch effect {
        case .armHoldTimer(let deadline):
            holdTimerWork?.cancel()
            holdTimerWork = schedule(at: deadline) { [weak self] in
                guard let self else { return }
                guard FlowGate.mayStartCommand(dictationBusy: self.machine.isBusy) else {
                    self.sendCommand(.escPressed(at: self.now()))
                    return
                }
                self.sendCommand(.holdElapsed(at: self.now()))
            }

        case .cancelHoldTimer:
            holdTimerWork?.cancel()
            holdTimerWork = nil

        case .captureSelection(let requestID):
            captureSelectionForCommand(requestID)

        case .startRecording(let requestID):
            startCommandRecording(requestID)

        case .showPill(let state):
            if state == .working {
                pill.showProcessing("Rewriting…")
            }

        case .hidePill:
            pill.hide()

        case .armMaxDuration(let requestID, let deadline):
            commandMaxDurationWork?.cancel()
            commandMaxDurationWork = schedule(at: deadline) { [weak self] in
                self?.sendCommand(.maxDurationReached(requestID: requestID, at: self?.now() ?? deadline))
            }

        case .finalizeRecording(let requestID):
            commandMaxDurationWork?.cancel()
            stopPillMeter()
            pill.showProcessing("Rewriting…")
            finalizeCommandRecording(requestID)

        case .submit(let requestID, let selection):
            submitCommand(requestID, selection: selection)

        case .cancelInFlight:
            commandInFlight?.cancel()
            commandInFlight = nil

        case .deleteRecording(let requestID):
            holdTimerWork?.cancel()
            commandMaxDurationWork?.cancel()
            stopPillMeter()
            selectionReader.cancel()
            activeCommandStreamer?.cancel()
            activeCommandStreamer = nil
            capturedCommandSelection = nil
            recorder.discard(requestID: requestID)
            store.delete(requestID)

        case .rememberOriginal:
            break

        case .pasteReplacement(let requestID, let text):
            let selectionNow = selectionReader.currentAccessibilitySelection()
            let outcome = paster.replaceSelection(
                text: text,
                requestID: requestID,
                capturedInBundleID: commandBundleID,
                selectionNow: selectionNow,
                selectionAtCapture: capturedCommandSelection
            )
            capturedCommandSelection = nil
            if case .copyOnly(let refusal) = outcome {
                let msg: String
                switch refusal {
                case .secureInputActive: msg = "Secure Input is on. Rewrite copied for manual paste."
                case .applicationChanged: msg = "App changed — copied rewrite to clipboard."
                case .selectionChanged: msg = "Selection could not be verified. Rewrite copied to clipboard."
                case .noFrontmostApplication, .shortcutUnavailable: msg = "Copied rewrite to clipboard."
                }
                pill.showToast(msg, isError: true, duration: 3.0)
            } else {
                pill.hide()
            }

        case .copyToClipboard(let text, let message):
            paster.copyOnly(text: text)
            pill.showToast(message, duration: 2.2)

        case .presentError(let error):
            stopPillMeter()
            pill.showToast(error.message, isError: true, duration: 3.5)

        case .notify(let message):
            pill.showToast(message, duration: 2.2)
        }
    }

    private func captureSelectionForCommand(_ requestID: UUID) {
        commandBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        paster.settlePendingRestore(requestID: requestID)
        selectionReader.read { [weak self] outcome, _ in
            guard let self else { return }
            if case .text(let text) = outcome {
                self.capturedCommandSelection = text
                self.commandSelectionPreview = String(text.prefix(40)).replacingOccurrences(of: "\n", with: " ")
            }
            self.sendCommand(.selectionCaptured(requestID: requestID, outcome: outcome, at: self.now()))
        }
    }

    private func startCommandRecording(_ requestID: UUID) {
        commandStartTime = Date()
        pill.updateLiveTranscript("")
        let streamer = coordinator.startStreamingSession { [weak self] partial in
            Task { @MainActor in
                guard let self, case .recording(let id, _) = self.commandMachine.state, id == requestID else { return }
                self.pill.updateLiveTranscript(partial)
            }
        }
        activeCommandStreamer = streamer
        do {
            try recorder.start(requestID: requestID, url: store.url(for: requestID)) { pcmChunk in
                streamer?.enqueuePCM16_16kHz(pcmChunk)
            }
        } catch {
            activeCommandStreamer?.cancel()
            activeCommandStreamer = nil
            sendCommandLater(.audioFailed(requestID: requestID, error: DictationError(code: .microphoneDenied, message: error.localizedDescription, requestID: requestID, retryable: false, userAction: ""), at: now()))
            return
        }

        pill.setTransforms(database.listTransforms())
        startPillMeter(isCommand: true)
        pill.showCommandRecording(
            appLabel: NSWorkspace.shared.frontmostApplication?.localizedName ?? "",
            selectionPreview: commandSelectionPreview,
            elapsedSeconds: 0
        )
    }

    private func finalizeCommandRecording(_ requestID: UUID) {
        switch recorder.stopAndFinalize() {
        case .success(let session):
            guard session.requestID == requestID else { return }
            sendCommandLater(.audioReady(requestID: requestID, at: now()))
        case .failure(let error):
            sendCommandLater(.audioFailed(requestID: requestID, error: DictationError(code: .audioCorrupt, message: error.localizedDescription, requestID: requestID, retryable: false, userAction: ""), at: now()))
        }
    }

    private func submitCommand(_ requestID: UUID, selection: String, transform: TransformSpec? = nil) {
        commandInFlight?.cancel()
        let audioURL = store.url(for: requestID)
        let streamer = activeCommandStreamer
        activeCommandStreamer = nil
        commandInFlight = Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await coordinator.processCommand(
                    requestID: requestID.uuidString.lowercased(),
                    audioURL: transform == nil ? audioURL : nil,
                    selectionText: selection,
                    transform: transform,
                    context: FieldContext(appName: NSWorkspace.shared.frontmostApplication?.localizedName ?? "", bundleID: commandBundleID ?? ""),
                    activeStreamer: streamer
                )
                guard !Task.isCancelled else { return }
                defer { self.hubModel.reloadHistory() }
                if res.verdict.ok {
                    let resp = CommandResponse(
                        requestID: requestID,
                        rewrittenText: res.rewrittenText,
                        unchanged: res.unchanged
                    )
                    self.sendCommand(.responseReceived(requestID: requestID, response: resp, at: self.now()))
                } else {
                    self.sendCommand(.requestFailed(requestID: requestID, error: DictationError(code: .commandRejected, message: res.verdict.message ?? "Rewrite rejected", requestID: requestID, retryable: false, userAction: ""), at: self.now()))
                }
            } catch is CancellationError {
                guard !Task.isCancelled else { return }
                let error = DictationError(code: .cancelled, message: "Voice edit was cancelled.",
                                           requestID: requestID, retryable: false, userAction: "")
                self.sendCommand(.requestFailed(requestID: requestID, error: error, at: self.now()))
            } catch {
                guard !Task.isCancelled else { return }
                let failure = DictationError.processingFailure(error, requestID: requestID)
                self.sendCommand(.requestFailed(requestID: requestID, error: failure, at: self.now()))
            }
        }
    }

    private func runSavedTransformFromPill(_ spec: TransformSpec) {
        guard case .recording(let requestID, let selection) = commandMachine.state else { return }
        sendCommand(.savedTransformChosen(requestID: requestID))
        recorder.discard(requestID: requestID)
        activeCommandStreamer?.cancel()
        activeCommandStreamer = nil
        commandMaxDurationWork?.cancel()
        stopPillMeter()
        pill.showProcessing("Running \(spec.name)…")
        submitCommand(requestID, selection: selection, transform: spec)
    }

    /// Capture only on an explicit shortcut or menu action. Choosing a transform sends
    /// the selection to the configured provider. Applying the result is a separate action.
    private func beginTransform() {
        guard !hubModel.checkingMicrophone, !meetingCapture.isBusy, !machine.isBusy, !commandMachine.isBusy,
              transformSession == nil else { return }
        guard let focus = TransformFocus.current() else {
            pill.showToast("Select text in an editable field first.", isError: true)
            return
        }
        let session = UUID()
        transformSession = session
        transformFocus = focus
        paster.settlePendingRestore(requestID: session)
        selectionReader.read { [weak self] outcome, _ in
            guard let self, self.transformSession == session else { return }
            guard focus.matchesCurrent(), case .text(let text) = outcome else {
                self.cancelTransform()
                self.pill.showToast("Select text in an editable field first.", isError: true)
                return
            }
            self.transformOriginal = text
            self.transformPanel.choose(self.database.listTransforms(), original: text)
        }
    }

    private func runTransform(_ spec: TransformSpec) {
        guard let session = transformSession, let original = transformOriginal,
              let focus = transformFocus, transformTask == nil else { return }
        transformPanel.close()
        pill.showProcessing("Running \(spec.name)…")
        transformTask = Task { [weak self] in
            guard let self else { return }
            // Restore the target's focus after dismissing the chooser. A changed
            // selection must never be sent to the provider.
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, transformSession == session else { return }
            guard TransformCommandPolicy.canApply(secureInput: IsSecureEventInputEnabled(),
                sameFocus: focus.matchesCurrent(), original: original,
                selected: selectionReader.currentAccessibilitySelection()) else {
                cancelTransform()
                pill.showToast("Selection changed or could not be verified. Nothing was sent.", isError: true)
                return
            }
            do {
                let result = try await coordinator.rewriteSelection(
                    selection: original, instruction: spec.instruction, transform: spec
                )
                guard !Task.isCancelled, transformSession == session else { return }
                transformTask = nil
                pill.hide()
                hubModel.reloadHistory()
                guard result.verdict.ok else {
                    cancelTransform()
                    pill.showToast(result.verdict.message ?? "Transform rejected.", isError: true)
                    return
                }
                transformResult = result.rewrittenText
                transformPanel.review(original: original, result: result.rewrittenText)
            } catch {
                guard !Task.isCancelled, transformSession == session else { return }
                cancelTransform()
                pill.showToast("Couldn’t complete the transform.", isError: true)
            }
        }
    }

    private func applyTransform() {
        guard let session = transformSession, let original = transformOriginal,
              let result = transformResult, let focus = transformFocus else { return }
        transformPanel.close()
        // Closing the nonactivating panel can restore the target's focus on the next turn.
        transformTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, !Task.isCancelled, transformSession == session else { return }
            let selected = selectionReader.currentAccessibilitySelection()
            guard TransformCommandPolicy.canApply(secureInput: IsSecureEventInputEnabled(),
                sameFocus: focus.matchesCurrent(), original: original, selected: selected) else {
                cancelTransform()
                pill.showToast("Selection changed. Nothing was replaced.", isError: true)
                return
            }
            let outcome = paster.replaceSelection(text: result, requestID: session,
                capturedInBundleID: focus.bundleID, selectionNow: selected, selectionAtCapture: original)
            cancelTransform()
            if case .replace = outcome {
                pill.showToast("Transform applied. Use Undo to restore the original.", duration: 3)
            } else {
                pill.showToast("Paste could not start. Result is on the clipboard.", isError: true)
            }
        }
    }

    private func cancelTransform() {
        guard transformSession != nil else { return }
        transformSession = nil
        transformTask?.cancel()
        transformTask = nil
        transformFocus = nil
        transformOriginal = nil
        transformResult = nil
        transformPanel.close()
        pill.hide()
    }

    // MARK: - Pill Metering & Timers

    private func startPillMeter(isCommand: Bool) {
        pillMeterTimer?.invalidate()
        lastMeterSecond = -1
        pillMeterTimer = Timer.scheduledTimer(withTimeInterval: 0.10, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.pillMeterTimer != nil, self.recorder.isRecording else { return }
                self.pill.pushLevel(self.recorder.currentLevel)
                // The waveform runs at 10 Hz. Labels and elapsed time only change once a second.
                guard let start = isCommand ? self.commandStartTime : self.captureStartTime else { return }
                let elapsed = Int(Date().timeIntervalSince(start))
                guard elapsed != self.lastMeterSecond else { return }
                self.lastMeterSecond = elapsed
                if isCommand {
                    guard case .recording = self.commandMachine.state else { return }
                    self.pill.showCommandRecording(
                        appLabel: NSWorkspace.shared.frontmostApplication?.localizedName ?? "",
                        selectionPreview: self.commandSelectionPreview,
                        elapsedSeconds: elapsed
                    )
                } else if case .recording(_, let mode, _) = self.machine.state {
                    self.updateRecordingPill(isHandsFree: mode == .handsFree)
                }
            }
        }
    }

    private func stopPillMeter() {
        pillMeterTimer?.invalidate()
        pillMeterTimer = nil
    }

    private func refreshCaptureTone() {
        cachedToneName = database.resolveTone(
            forBundleID: captureContext.bundleID, overrideToneID: manualToneOverrideID
        )?.name ?? "Smart Auto"
    }

    private func updateRecordingPill(isHandsFree: Bool) {
        let elapsed = Int(Date().timeIntervalSince(captureStartTime ?? Date()))
        let copying = !captureSaveToNotes && captureContext.isEditableField && IsSecureEventInputEnabled()
        pill.showRecording(
            isHandsFree: isHandsFree,
            appLabel: captureContext.appName,
            toneName: cachedToneName,
            micName: copying ? "Secure Input is on. Clipboard only." : cachedMicRouteName,
            elapsedSeconds: elapsed,
            maxSeconds: Int(machine.timing.maxRecordingSeconds)
        )
    }

    private func schedule(at deadline: Timestamp, block: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        let delay = max(0, deadline - now())
        return Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            block()
        }
    }

    // MARK: - Permissions

    private func startPermissionPolling() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let current = Permissions.current()
                guard current != self.machine.permissions else { return }
                self.send(.permissionsChanged(current, at: self.now()))
                self.sendCommand(.permissionsChanged(current, at: self.now()))
                if current.accessibilityGranted && !self.hotkeys.isRunning {
                    self.hotkeys.start()
                }
                self.refreshStatusIcon()
            }
        }
    }

    // MARK: - Menu Bar

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.imagePosition = .imageOnly
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        menuNeedsUpdate(menu)
        item.menu = menu
        statusItem = item
    }

    private func refreshStatusIcon() {
        guard let item = statusItem else { return }
        let status = commandMachine.isBusy ? .recording(.hold) : machine.menuStatus
        if let button = item.button {
            let symbolName: String
            if hotkeys.isPaused {
                symbolName = "pause.circle"
            } else {
                switch status {
                case .idle: symbolName = "waveform"
                case .recording(.hold): symbolName = "mic.fill"
                case .recording(.handsFree): symbolName = "mic.badge.plus"
                case .working: symbolName = "ellipsis.circle"
                case .error: symbolName = "exclamationmark.triangle"
                case .needsPermission: symbolName = "exclamationmark.shield"
                }
            }
            let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Personal Flow")
            image?.isTemplate = true
            button.image = image
        }
    }

    // Hotkey events change the icon only. Read settings and build actions when opened.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let openItem = NSMenuItem(title: "Open Personal Flow…", action: #selector(openHubWindow), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)
        if IsSecureEventInputEnabled() {
            let warning = NSMenuItem(title: "Secure Input is on. Dictations will be copied.", action: nil, keyEquivalent: "")
            warning.isEnabled = false
            menu.addItem(warning)
        }

        let noteItem = NSMenuItem(title: "Record Quick Note", action: #selector(recordQuickNoteMenu), keyEquivalent: "n")
        noteItem.target = self
        noteItem.isEnabled = !meetingCapture.isBusy && !machine.isBusy && !commandMachine.isBusy
        menu.addItem(noteItem)

        let transformItem = NSMenuItem(title: "Transform Selection…", action: #selector(transformSelectionMenu), keyEquivalent: "")
        transformItem.target = self
        transformItem.isEnabled = !meetingCapture.isBusy && !machine.isBusy && !commandMachine.isBusy && transformSession == nil
        menu.addItem(transformItem)

        let pauseTitle = hotkeys.isPaused ? "Resume Hotkeys" : "Pause Hotkeys (Wispr Side-by-Side)"
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(togglePauseHotkeys), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)

        // Active Tone submenu
        let toneMenu = NSMenu()
        let autoItem = NSMenuItem(title: "Smart Auto (Per-App)", action: #selector(selectToneOverride(_:)), keyEquivalent: "")
        autoItem.target = self
        autoItem.representedObject = ""
        autoItem.state = (manualToneOverrideID == nil) ? .on : .off
        toneMenu.addItem(autoItem)
        toneMenu.addItem(.separator())
        for tone in database.listTones() where tone.id != "auto" {
            let tItem = NSMenuItem(title: tone.name, action: #selector(selectToneOverride(_:)), keyEquivalent: "")
            tItem.target = self
            tItem.representedObject = tone.id
            tItem.state = (manualToneOverrideID == tone.id) ? .on : .off
            toneMenu.addItem(tItem)
        }
        let toneRoot = NSMenuItem(title: "Active Tone", action: nil, keyEquivalent: "")
        toneRoot.isEnabled = true
        toneRoot.submenu = toneMenu
        menu.addItem(toneRoot)

        soundCues.isEnabled = database.getSettingBool("sound_cues_enabled", default: true)
        let soundItem = NSMenuItem(title: "Sound Cues", action: #selector(toggleSoundCues), keyEquivalent: "")
        soundItem.target = self
        soundItem.state = soundCues.isEnabled ? .on : .off
        menu.addItem(soundItem)

        hubModel.lastSyncAt = database.getSetting("last_sync_at") ?? "Never"
        let syncItem = NSMenuItem(title: "Sync Now (\(hubModel.lastSyncAt))", action: #selector(syncNowMenu), keyEquivalent: "")
        syncItem.target = self
        syncItem.isEnabled = hubModel.config.hasSyncConfig && !hubModel.isSyncing
        menu.addItem(syncItem)

        menu.addItem(.separator())

        if case .error(let code) = machine.menuStatus {
            let errItem = NSMenuItem(title: "Last error: \(code.rawValue)", action: nil, keyEquivalent: "")
            errItem.isEnabled = false
            menu.addItem(errItem)
            if machine.retryableRequestID != nil {
                let retryItem = NSMenuItem(title: "Retry Last Recording", action: #selector(retryMenu), keyEquivalent: "")
                retryItem.target = self
                menu.addItem(retryItem)
            }
            menu.addItem(.separator())
        }

        if let missing = machine.permissions.missing {
            let permTitle = missing == .microphone ? "Grant Microphone Access…" : "Grant Accessibility Access…"
            let permItem = NSMenuItem(title: permTitle, action: #selector(openPermissionSettings), keyEquivalent: "")
            permItem.target = self
            menu.addItem(permItem)
            menu.addItem(.separator())
        }

        let undoQuickText = NSMenuItem(title: "Undo Last Quick Text", action: #selector(undoQuickTextMenu), keyEquivalent: "")
        undoQuickText.target = self
        undoQuickText.isEnabled = quickText.canUndo
        menu.addItem(undoQuickText)

        let pasteItem = NSMenuItem(title: "Paste Last Dictation", action: #selector(pasteLastMenu), keyEquivalent: "")
        pasteItem.target = self
        pasteItem.isEnabled = machine.lastDictation != nil && !machine.isBusy
        menu.addItem(pasteItem)

        let quitItem = NSMenuItem(title: "Quit Personal Flow", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func undoQuickTextMenu() {
        quickText.undoLast()
    }

    @objc private func openHubWindow() {
        hubWindow.show()
    }

    @objc private func recordQuickNoteMenu() {
        startQuickNoteDictation()
    }

    @objc private func transformSelectionMenu() {
        beginTransform()
    }

    @objc private func togglePauseHotkeys() {
        setHotkeysPaused(!hotkeys.isPaused)
        hubModel.hotkeysPaused = hotkeys.isPaused
    }

    private func setHotkeysPaused(_ paused: Bool) {
        if paused { quickText.stop() }
        hotkeys.isPaused = paused
        if paused {
            transformShortcut.stop()
            cancelTransform()
            hubModel.transformShortcutStatus = "Paused"
        } else {
            updateTransformShortcutRegistration()
        }
        refreshStatusIcon()
    }

    private func updateTransformShortcutRegistration() {
        let preference = hubModel.transformShortcut
        let registered = transformShortcut.configure(preference)
        hubModel.transformShortcutStatus = registered
            ? preference.title : "Shortcut unavailable. Use the menu or choose another."
    }

    private func changeTransformShortcut(_ preference: TransformShortcutPreference) {
        guard !hotkeys.isPaused, preference != hubModel.transformShortcut else { return }
        guard transformShortcut.configure(preference) else {
            hubModel.transformShortcutStatus = "Shortcut conflicts with another app. Previous choice kept."
            return
        }
        hubModel.transformShortcut = preference
        hubModel.transformShortcutStatus = preference.title
        UserDefaults.standard.set(preference.rawValue, forKey: "selection_transform_shortcut")
    }

    @objc private func selectToneOverride(_ sender: NSMenuItem) {
        let id = sender.representedObject as? String ?? ""
        manualToneOverrideID = id.isEmpty ? nil : id
        if case .recording = machine.state { refreshCaptureTone() }
        refreshStatusIcon()
    }

    @objc private func toggleSoundCues() {
        let next = !database.getSettingBool("sound_cues_enabled", default: true)
        try? database.setSettings(["sound_cues_enabled": next ? "1" : "0"])
        soundCues.isEnabled = next
        refreshStatusIcon()
    }

    @objc private func syncNowMenu() {
        Task {
            await hubModel.syncNow()
            refreshStatusIcon()
        }
    }

    private func watchPasteForVocabulary(pastedText: String) {
        editWatcher.watchAfterPaste(pastedText: pastedText) { [weak self] wrong, correct in
            guard let self else { return }
            let alreadyExists = self.database.listVocabulary().contains {
                $0.wrong.caseInsensitiveCompare(wrong) == .orderedSame
            }
            guard !alreadyExists else { return }
            self.pill.showToast(
                "Learn \"\(wrong)\" → \"\(correct)\"?",
                actionTitle: "Learn",
                duration: 6.0
            ) { [weak self] in
                guard let self else { return }
                if self.hubModel.addVocabulary(wrong: wrong, correct: correct) {
                    self.pill.showToast("Added to Dictionary", duration: 1.8)
                } else {
                    self.pill.showToast("Couldn’t save the dictionary term.", isError: true)
                }
            }
        }
    }

    @objc private func retryMenu() {
        send(.retryRequested(at: now()))
    }

    @objc private func pasteLastMenu() {
        send(.pasteLastRequested(at: now()))
    }

    @objc private func openPermissionSettings() {
        if let missing = machine.permissions.missing {
            switch missing {
            case .microphone: Permissions.openMicrophoneSettings()
            case .accessibility: Permissions.openAccessibilitySettings()
            }
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
