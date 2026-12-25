import AppKit
import Carbon.HIToolbox
import PersonalFlowContracts
import PersonalFlowCore

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var machine = DictationStateMachine()
    private var commandMachine = CommandStateMachine()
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
    private lazy var voice = VoiceControl(recorder: recorder, coordinator: coordinator, pill: pill, soundCues: soundCues,
                                          directory: Self.commandDirectory)
    private var transformStyle: ToneProfile?
    /// False when the text cannot be edited or its place is no longer known. The result can then be copied.
    private var transformCanReplace = false
    /// The press that put the list away must not bring it back as a tap.
    private var pressClosedTransform = false
    private let hubModel: HubModel
    private let hubWindow: HubWindowController
    private let meetingArchive: MeetingArchive
    private let meetingCapture: MeetingCaptureService
    /// A style for this dictation, or for the next one when it is picked in the menu.
    private var pick = StylePick()

    private var statusItem: NSStatusItem?
    private var permissionTimer: Timer?
    private var pillMeterTimer: Timer?
    private var tapWindowWork: Task<Void, Never>?
    private var maxDurationWork: Task<Void, Never>?
    private var commandMaxDurationWork: Task<Void, Never>?
    private var holdTimerWork: Task<Void, Never>?
    private var inFlight: Task<Void, Never>?
    private var commandInFlight: Task<Void, Never>?
    private var deadlineWork: Task<Void, Never>?
    private var commandDeadlineWork: Task<Void, Never>?
    private var retentionWork: Task<Void, Never>?
    /// The live connections, each tied to its request so a late cleanup cannot close a newer one.
    private var liveStream: LiveStream?
    private var commandStream: LiveStream?

    private struct LiveStream {
        let requestID: UUID
        let streamer: any RealtimeTranscriptionStreamer
    }

    private var captureStartTime: Date?
    private var submittedAt: Timestamp = 0
    private var recordedDurationMS = 0
    private var captureContext = FieldContext()
    private var captureSaveToNotes = false
    private var captureStartBundleID: String?
    private var lastMeterSecond = -1
    private var captureStyle = ToneProfile.builtInDefaults[0]
    private var cachedMicRouteName = "Default Microphone"
    private var commandBundleID: String?
    /// What to look at in the last voice edit, once it is in place.
    private var commandNotice: String?
    private var commandStartTime: Date?
    private var capturedCommandSelection: String?

    /// Speech is people's hardest thing to repeat, and most let go of the key on the last syllable.
    private static let releaseTail: Duration = .milliseconds(180)
    private static let commandDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("PersonalFlowCommands", isDirectory: true)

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
        self.hubModel = HubModel(coordinator: coordinator, archive: archive)
        self.hubWindow = HubWindowController(model: hubModel)
        super.init()
    }

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        AXFocus.limitWaiting()
        importPendingKeysIfPresent()
        // Nothing can be recording yet, so anything unfinished was cut off last time.
        try? database.recoverInterruptedRecordings(grace: 0)
        try? FileManager.default.removeItem(at: Self.commandDirectory)
        restoreLastDictation()
        coordinator.sweepIfDue()
        retentionWork = coordinator.sweepDaily { [weak self] in
            guard let self else { return false }
            return !self.machine.isBusy && !self.recorder.isRecording
        }
        soundCues.isEnabled = database.getSettingBool("sound_cues_enabled", default: true)
        hubModel.meetingCapture = meetingCapture
        meetingCapture.canStart = { [weak self] in
            guard let self else { return false }
            return !self.hubModel.checkingMicrophone && !self.machine.isBusy && !self.commandMachine.isBusy && !self.voice.isBusy
                && !self.recorder.isRecording && self.transformSession == nil
        }
        meetingCapture.refreshRecovery()
        MeetingCalendarAlerts.shared.start()
        hubModel.onTransformShortcutChange = { [weak self] preference in
            self?.changeTransformShortcut(preference)
        }

        NSApp.mainMenu = MainMenu.make()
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
            self.voice.cancel()
        }
        hotkeys.onOtherInput = { [weak self] isPointer in
            guard let self, !(isPointer && self.pill.contains(NSEvent.mouseLocation)) else { return }
            self.voice.distracted()
        }
        pill.onApprove = { [weak self] in self?.voice.approve() }
        voice.onChange = { [weak self] in self?.refreshStatusIcon() }
        pill.onWand = { [weak self] in
            guard let self, case .recording = self.commandMachine.state else { return }
            // The choice is made by hand now, so what was being said is dropped. The text it was about is not.
            // Where the wand cannot open, the recording goes on.
            guard !IsSecureEventInputEnabled(), !AXContextReader.isPrivate(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
            else { return NSSound.beep() }
            let captured = self.capturedCommandSelection
            self.sendCommand(.escPressed(at: self.now()))
            self.beginTransform(captured: captured)
        }
        pill.onPickStyle = { [weak self] id in
            self?.pick = StylePick(id: id, isForThisRecording: true)
            self?.refreshCaptureStyle()
        }
        pill.onMakeDefault = { [weak self] in
            guard let self else { return }
            self.setDefaultStyle(self.captureStyle.id)
        }
        pill.onUseSuited = { [weak self] in
            guard let self, let kind = self.captureStyle.tuning else { return }
            self.pick = StylePick()
            self.useStyle(kind, inApp: self.captureContext.bundleID, named: self.captureContext.appName)
            self.refreshCaptureStyle()
        }

        hubModel.onBindingsChanged = { [weak self] newBindings in
            self?.hotkeys.updateBindings(newBindings)
            self?.refreshStatusIcon()
        }
        hubModel.onChoosingTrigger = { [weak self] choosing in self?.hotkeys.isChoosing = choosing }
        hubModel.isShortcutFree = { [weak self] chord in self?.hotkeys.isFree(chord) ?? true }
        hubModel.onTestingTriggers = { [weak self] report in self?.hotkeys.onTest = report }
        hotkeys.onShortcutTrouble = { [weak self] trouble in self?.hubModel.takenShortcuts = trouble }
        hubModel.onTogglePause = { [weak self] paused in
            self?.setHotkeysPaused(paused)
        }
        hubModel.canCheckMicrophone = { [weak self] in
            guard let self else { return false }
            return !self.machine.isBusy && !self.commandMachine.isBusy && !self.voice.isBusy
                && !self.recorder.isRecording && !self.meetingCapture.holdsMicrophone
        }
        hubModel.onRecordQuickNote = { [weak self] in
            self?.startQuickNoteDictation()
        }
        hubModel.onSoundCuesChanged = { [weak self] enabled in self?.soundCues.isEnabled = enabled }

        hotkeys.onPointerDown = { [weak self] in self?.quickText.cancelPending() }
        hotkeys.onTypingBoundary = { [weak self] boundary in
            guard let self else { return }
            guard !self.machine.isBusy, !self.commandMachine.isBusy, !self.voice.isBusy, self.transformSession == nil,
                  !self.meetingCapture.holdsMicrophone else { self.quickText.stop(); return }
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
        transformPanel.model.onCleanUp = { [weak self] in self?.cleanUpTransform() }
        transformPanel.model.onChoose = { [weak self] style in self?.runTransform(style) }
        transformPanel.model.onCancel = { [weak self] in self?.cancelTransform() }
        transformPanel.model.onApply = { [weak self] in self?.applyTransform() }
        transformPanel.model.onBack = { [weak self] in self?.offerTransforms() }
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
            showMissingPermission(missing)
        }
        startPermissionPolling()
        observeSystem()
        refreshStatusIcon()
        FlowLog.event("app.launched")
        if perms.canDictate && hotkeys.isRunning { FlowLog.event("hotkey.ready") }
        if hubModel.config.hasAnyTranscriptionKey { FlowLog.event("transcription.configured") }

        coordinator.triggerBackgroundSync()
    }

    private func restoreLastDictation() {
        guard let last = database.listHistory(limit: 50).first(where: {
            $0.source == .macDictation && $0.state == .delivered && !$0.deliveredText.isEmpty
        }), let id = UUID(uuidString: last.id) else { return }
        machine.restoreLast(.init(requestID: id, text: last.deliveredText, rawText: last.rawText,
                                  polished: last.rawText != last.deliveredText))
    }

    /// Going to sleep or switching user ends a recording the normal way, so it is transcribed.
    private func observeSystem() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(systemWillPause), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(systemDidWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func systemWillPause() {
        send(.stopRequested(at: now()))
        if case .recording = commandMachine.state { sendCommand(.escPressed(at: now())) }
        voice.cancel()
        coordinator.sendWaitingSync()
    }

    @objc private func systemDidWake() { coordinator.syncIfStale() }

    private func showMissingPermission(_ missing: MissingPermission) {
        let message = missing == .microphone
            ? DictationError.microphoneDenied().message : DictationError.accessibilityDenied().message
        pill.showToast(message, actionTitle: "Open Settings", isError: true, duration: 6) { [weak self] in
            self?.openPermissionSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        hubWindow.show()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        keepUnfinishedDictation()
        voice.cancel()
        hubModel.records.saveEverything()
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

    /// Quitting mid-dictation leaves the words in History with a Retry button.
    private func keepUnfinishedDictation() {
        switch machine.state {
        case .recording(let id, _, _), .finalizing(let id):
            _ = recorder.stopAndFinalize(requestID: id)
            _ = try? coordinator.saveForRetry(
                requestID: Self.key(id), audioURL: recordingURL(id), source: .macDictation,
                code: "interrupted", message: "Personal Flow closed before this was transcribed.", context: captureContext,
                styleID: pick.id
            )
        case .transcribing(let id):
            coordinator.interrupt(requestID: Self.key(id))
        case .idle, .error:
            recorder.discard()
        }
    }

    private static func key(_ id: UUID) -> String { id.uuidString.lowercased() }

    private func recordingURL(_ id: UUID) -> URL {
        database.recordingsDirectory.appendingPathComponent(Self.key(id) + ".wav")
    }

    /// Spoken edits are instructions, not dictations, so their audio never enters History.
    private func commandURL(_ id: UUID) -> URL {
        Self.commandDirectory.appendingPathComponent(Self.key(id) + ".wav")
    }

    private func now() -> Timestamp { ProcessInfo.processInfo.systemUptime }

    // MARK: - Input

    private func handle(_ action: HotkeyManager.Action, at timestamp: Timestamp) {
        if case .commandDown = action { pressClosedTransform = transformSession != nil }
        switch action {
        // The wand on the pill is clicked while the key is still held. Letting go of it closes nothing.
        case .dictateUp, .clickUp, .clickReleaseMissed, .controlUp, .commandUp, .commandChord, .commandTapped: break
        default: cancelTransform()
        }
        switch action {
        case .dictateDown, .clickDown:
            // The click that ends a command, or belongs to the double click before it, is no new dictation.
            if action == .clickDown, voice.press(at: timestamp) { return }
            soundCues.isEnabled = database.getSettingBool("sound_cues_enabled", default: true)
            if let missing = machine.permissions.missing {
                showMissingPermission(missing)
                return
            }
            if let refusal = FlowGate.dictationRefusal(
                meeting: meetingCapture.holdsMicrophone, microphoneCheck: hubModel.checkingMicrophone,
                commandBusy: commandMachine.isBusy || voice.isBusy
            ) {
                FlowLog.event("dictation.refused_busy")
                pill.showNotice(refusal)
                return
            }
            if !machine.isBusy { captureSaveToNotes = false }
            send(action == .clickDown ? .clickDown(at: timestamp) : .hotkeyDown(at: timestamp))
        case .dictateUp:
            send(.hotkeyUp(at: timestamp))
        case .clickUp:
            voice.released()
            send(.clickUp(at: timestamp))
        case .clickReleaseMissed:
            voice.released()
            send(.clickReleaseMissed(at: timestamp))
        case .controlDown:
            if !voice.press(at: timestamp) { startControl(at: timestamp) }
        case .controlUp:
            voice.released()
        case .dictateChord:
            let wasBusy = machine.isBusy
            send(.triggerUsedInShortcut(at: timestamp))
            if wasBusy, !machine.isBusy { FlowLog.event("dictation.cancelled_shortcut") }
        case .cancel:
            if machine.isBusy { FlowLog.event("dictation.cancelled_esc", requestID: machine.currentRequestID) }
            send(.escPressed(at: timestamp))
            sendCommand(.escPressed(at: timestamp))
            voice.cancel()
        case .pasteLast:
            // It would take the pill away while the microphone is on or a question waits.
            if voice.isBusy { return }
            send(.pasteLastRequested(at: timestamp))
            sendCommand(.pasteLastFired(at: timestamp))
        case .commandDown:
            sendCommand(.keyDown(at: timestamp))
        case .commandUp:
            sendCommand(.keyUp(at: timestamp))
        case .commandChord:
            sendCommand(.triggerUsedInShortcut(at: timestamp))
        case .commandTapped:
            if !pressClosedTransform { beginTransform(byTap: true) }
        }
    }

    /// Listens for one command for the Mac, after a double click or its own trigger.
    private func startControl(at timestamp: Timestamp) {
        soundCues.isEnabled = database.getSettingBool("sound_cues_enabled", default: true)
        if let missing = machine.permissions.missing { return showMissingPermission(missing) }
        let refusal = FlowGate.dictationRefusal(
            meeting: meetingCapture.holdsMicrophone, microphoneCheck: hubModel.checkingMicrophone,
            commandBusy: commandMachine.isBusy
        ) ?? (machine.isBusy ? FlowGate.commandBusyMessage : nil)
        if let refusal { return pill.showNotice(refusal) }
        hotkeys.onTest = nil
        // Its question would come over the pill.
        editWatcher.cancel()
        voice.start(at: timestamp)
    }

    /// Why the microphone cannot be used for something new, or nil when it is free.
    private var microphoneInUse: String? {
        FlowGate.microphoneInUse(meeting: meetingCapture.holdsMicrophone, microphoneCheck: hubModel.checkingMicrophone)
    }

    private func importPendingKeysIfPresent() {
        let url = database.rootDirectory.appendingPathComponent("pending-keys.json")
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
        func entered(_ key: String?) -> String? {
            guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return nil }
            return key
        }
        let groq = entered(pending.groqKey), deepgram = entered(pending.deepgramKey)
        guard groq != nil || deepgram != nil else { return }
        do {
            hubModel.config = try coordinator.vault.updateConfig {
                if let groq { $0.groqKey = groq; $0.groqTurboEnabled = true }
                if let deepgram { $0.deepgramKey = deepgram }
            }
        } catch {
            hubModel.statusBanner = "Couldn’t save keys. Check Keychain access and enter your keys in Settings."
        }
    }

    private func startQuickNoteDictation() {
        if let reason = microphoneInUse {
            pill.showNotice(reason)
            return
        }
        guard !machine.isBusy, !commandMachine.isBusy, !voice.isBusy else {
            // Nothing shows over a running recording, which already says what is happening.
            pill.showNotice("Still working on the last one. Try again in a moment.")
            return
        }
        captureSaveToNotes = true
        // Its button has to be able to stop it.
        hotkeys.onTest = nil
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

        case .startControl(let time):
            startControl(at: time)

        case .armMaxDuration(let requestID, let deadline):
            maxDurationWork?.cancel()
            maxDurationWork = schedule(at: deadline) { [weak self] in
                self?.send(.maxDurationReached(requestID: requestID, at: self?.now() ?? deadline))
            }

        case .armTapWindow(let requestID, let deadline):
            tapWindowWork?.cancel()
            // A second tap may already be waiting in the event queue. Give it time to arrive.
            tapWindowWork = schedule(at: deadline + 0.06) { [weak self] in
                FlowLog.event("dictation.tap_discarded", requestID: requestID)
                self?.send(.tapWindowExpired(requestID: requestID, at: self?.now() ?? deadline))
            }

        case .modeEngaged(_, let mode):
            updateRecordingPill(isHandsFree: mode == .handsFree)

        case .finalizeRecording(let requestID):
            tapWindowWork?.cancel()
            maxDurationWork?.cancel()
            stopPillMeter()
            pill.showProcessing("Transcribing…")
            finalizeRecording(requestID)

        case .submit(let requestID):
            pill.showProcessing("Transcribing…")
            submit(requestID)

        case .keepRecording(let requestID):
            keepCancelledRecording(requestID)

        case .deleteRecording(let requestID):
            if machine.currentRequestID == nil {
                tapWindowWork?.cancel()
                maxDurationWork?.cancel()
                stopPillMeter()
                pill.hide()
                captureSaveToNotes = false
            }
            pick.recordingEnded()
            closeLiveStream(requestID)
            recorder.discard(requestID: requestID)
            // Once a dictation has a History row, that row owns the audio.
            if database.historyItem(id: Self.key(requestID)) == nil {
                try? FileManager.default.removeItem(at: recordingURL(requestID))
            }

        case .paste(let requestID, let text):
            let shouldSaveNote = captureSaveToNotes || !captureContext.isEditableField
            captureSaveToNotes = false
            guard !shouldSaveNote else {
                paster.copyOnly(text: text)
                pill.showToast("Saved as a note and copied", actionTitle: "Open") { [weak self] in
                    self?.hubModel.show(.notes)
                    self?.hubWindow.show()
                }
                return
            }
            if paste(text, requestID: requestID, startedInBundleID: captureStartBundleID, waited: now() - submittedAt) {
                watchPasteForVocabulary(pastedText: text)
            }

        case .pasteAgain(let requestID, let text):
            editWatcher.cancel()
            paste(text, requestID: requestID, startedInBundleID: nil, waited: 0)

        case .replaceWithRaw(let requestID, let rawText):
            // The words that come back are no correction to learn from.
            editWatcher.cancel()
            // In another app or field he wants the text there, not the last paste changed.
            if paster.leftLastPaste, let last = machine.lastDictation, last.requestID == requestID {
                paste(last.text, requestID: requestID, startedInBundleID: nil, waited: 0)
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch await self.paster.backtrackWithRaw(rawText: rawText, requestID: requestID) {
                case .undoAndPasteRaw:
                    self.pill.showToast("Switched to your original words", duration: 1.6)
                case .copyRawOnly:
                    self.pill.showToast("Original words copied. Press ⌘V to paste.")
                case nil:
                    self.pill.showNotice("Undone. The clipboard changed, so your original words were not pasted.")
                }
            }

        case .presentError(let error):
            stopPillMeter()
            // A dictation that ended here has no more use for its live connection.
            if let requestID = error.requestID { closeLiveStream(requestID) }
            if error.retryable { notifier.show(error.message) } else { captureSaveToNotes = false }
            pill.showToast(error.message, actionTitle: error.retryable ? "Retry" : nil, isError: true,
                           duration: error.retryable ? 8 : 4) { [weak self] in
                guard let self else { return }
                self.send(.retryRequested(at: self.now()))
            }

        case .notify(let message):
            pill.showNotice(message)
        }
    }

    /// Returns true when the text went into the app rather than only onto the clipboard.
    @discardableResult
    private func paste(_ text: String, requestID: UUID, startedInBundleID: String?, waited: TimeInterval) -> Bool {
        let decision = paster.deliver(
            text: text, requestID: requestID, startedInBundleID: startedInBundleID, waited: waited,
            mayReadField: readsFields
        )
        guard case .copyOnly(let reason) = decision.action else {
            soundCues.play(.pasted)
            if decision.noTextField {
                pill.showToast("No text field found. Your words are on the clipboard.", duration: 5)
            } else {
                pill.hide()
            }
            machine.handle(.pasted(requestID: requestID, at: now()))
            return true
        }
        let why = switch reason {
        case .secureInputActive: "Secure Input is on. "
        case .applicationChanged: "You switched apps. "
        default: ""
        }
        pill.showToast(why + "Copied. Press ⌘V to paste.", isError: !why.isEmpty, duration: 5)
        return false
    }

    private func closeLiveStream(_ requestID: UUID) {
        guard let live = liveStream, live.requestID == requestID else { return }
        live.streamer.cancel()
        liveStream = nil
    }

    private func closeCommandStream(_ requestID: UUID) {
        guard let live = commandStream, live.requestID == requestID else { return }
        live.streamer.cancel()
        commandStream = nil
    }

    /// The microphone opens before anything else. Looking up the field, the dictionary and the keys
    /// can take a moment, and he is already speaking.
    private func startRecording(_ requestID: UUID) {
        let began = now()
        editWatcher.cancel()
        let app = NSWorkspace.shared.frontmostApplication
        captureContext = FieldContext(appName: app?.localizedName ?? "", bundleID: app?.bundleIdentifier ?? "")
        captureStartBundleID = app?.bundleIdentifier
        captureStartTime = Date()
        recordedDurationMS = 0
        cachedMicRouteName = "Microphone"
        pill.updateLiveTranscript("")

        let relay = ChunkRelay()
        do {
            try recorder.start(requestID: requestID, url: recordingURL(requestID)) { relay.enqueue($0) }
        } catch {
            sendLater(.audioFailed(requestID: requestID, error: Self.startFailure(error, requestID), at: now()))
            return
        }
        FlowLog.measurement("dictation.microphone_open_ms", requestID: requestID, value: Int((now() - began) * 1000))
        soundCues.play(.start)
        startPillMeter(isCommand: false)
        updateRecordingPill(isHandsFree: false)
        // Next turn, so the pill is on screen first.
        Task { @MainActor [weak self] in
            guard let self, self.machine.currentRequestID == requestID else { return }
            self.prepareDictation(requestID, relay: relay)
        }
    }

    /// Context Awareness: whether dictation may look at the field it is going into.
    private var readsFields: Bool { database.getSettingBool("context_awareness_enabled", default: true) }

    private func prepareDictation(_ requestID: UUID, relay: ChunkRelay) {
        captureContext = AXContextReader.captureContext(enabled: readsFields)
        cachedMicRouteName = recorder.currentRouteName
        refreshCaptureStyle()
        let streamer = coordinator.startStreamingSession(context: captureContext) { [weak self] partial in
            Task { @MainActor in
                guard let self, self.liveStream?.requestID == requestID else { return }
                self.pill.updateLiveTranscript(partial)
            }
        }
        liveStream = streamer.map { LiveStream(requestID: requestID, streamer: $0) }
        relay.connect(streamer)
        if case .recording(_, let mode, _) = machine.state { updateRecordingPill(isHandsFree: mode == .handsFree) }
    }

    private static func startFailure(_ error: any Error, _ requestID: UUID) -> DictationError {
        var code = ErrorCode.audioCorrupt
        if case AudioRecorder.RecorderError.microphoneDenied = error { code = .microphoneDenied }
        return DictationError(code: code, message: error.localizedDescription, requestID: requestID, retryable: false)
    }

    private func finalizeRecording(_ requestID: UUID) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.releaseTail)
            guard let self, case .finalizing(let current) = self.machine.state, current == requestID else { return }
            let result = self.recorder.stopAndFinalize(requestID: requestID)
            self.soundCues.play(.stop)
            switch result {
            case .success(let recording):
                self.recordedDurationMS = Int(recording.seconds * 1000)
                self.send(.audioReady(requestID: requestID, at: self.now()))
            case .failure(let error):
                self.send(.audioFailed(requestID: requestID, error: self.keepPartialRecording(requestID, error), at: self.now()))
            }
        }
    }

    /// Esc. The words wait in History in case he pressed it for something else.
    private func keepCancelledRecording(_ requestID: UUID) {
        tapWindowWork?.cancel()
        maxDurationWork?.cancel()
        deadlineWork?.cancel()
        stopPillMeter()
        closeLiveStream(requestID)
        // Closes the file if it is still open. What it holds is kept even if the microphone failed.
        _ = recorder.stopAndFinalize(requestID: requestID)
        var notice: String? = "Cancelled. Kept in Records"
        var failed = false
        do {
            let kept = try coordinator.cancelKeepingRecording(
                requestID: Self.key(requestID), audioURL: recordingURL(requestID),
                source: captureSaveToNotes ? .macNote : .macDictation, context: captureContext, styleID: pick.id
            )
            if !kept {
                try? FileManager.default.removeItem(at: recordingURL(requestID))
                notice = nil
            }
        } catch {
            // The file is still in the recordings folder, and the next launch adds it to History.
            FlowLog.failure("dictation.cancelled_not_saved", code: .cancelled, requestID: requestID)
            notice = "Cancelled. The recording is saved but could not be added to Records yet."
            failed = true
        }
        inFlight?.cancel()
        inFlight = nil
        captureSaveToNotes = false
        pick = StylePick()
        pill.hide()
        if let notice { pill.showToast(notice, isError: failed, duration: 3) }
        hubModel.reloadHistory()
    }

    /// The microphone failed partway. Whatever it heard goes into History with a Retry button.
    private func keepPartialRecording(_ requestID: UUID, _ error: any Error) -> DictationError {
        var kept = true
        do {
            let item = try coordinator.saveForRetry(
                requestID: Self.key(requestID), audioURL: recordingURL(requestID), source: .macDictation,
                code: ErrorCode.audioCorrupt.rawValue, message: error.localizedDescription, context: captureContext,
                styleID: pick.id
            )
            recordedDurationMS = item?.durationMS ?? 0
            kept = item != nil
            // Its row has the style now, for Retry.
            if kept { pick = StylePick() }
        } catch {
            // The file is still in the recordings folder, and the next launch adds it to History.
            FlowLog.failure("audio.partial_not_saved", code: .audioCorrupt, requestID: requestID)
        }
        pick.recordingEnded()
        if kept { hubModel.reloadHistory() }
        let message = kept ? AudioRecorder.RecorderError.incomplete : .emptyRecording
        return DictationError(code: .audioCorrupt, message: message.localizedDescription, requestID: requestID, retryable: kept)
    }

    private func submit(_ requestID: UUID) {
        inFlight?.cancel()
        submittedAt = now()
        let audioURL = recordingURL(requestID)
        let durationMS = recordedDurationMS
        let context = captureContext
        let saveToNotes = captureSaveToNotes || !context.isEditableField
        let streamer = liveStream?.requestID == requestID ? liveStream?.streamer : nil
        liveStream = nil
        // Sending a failed recording again keeps the style it was made with.
        let style = pick.id ?? database.historyItem(id: Self.key(requestID))?.toneID
        pick = StylePick()

        // Long recordings take longer to send. Past this he gets the choice back instead of a
        // spinner, and the audio waits in History.
        deadlineWork?.cancel()
        deadlineWork = schedule(at: submittedAt + DictationCoordinator.timeLimit(durationMS: durationMS)) { [weak self] in
            guard let self, self.machine.currentRequestID == requestID else { return }
            self.coordinator.interrupt(requestID: Self.key(requestID))
            self.inFlight?.cancel()
            self.inFlight = nil
            self.send(.requestFailed(requestID: requestID, error: DictationError(
                code: .busyTimeout, message: "This is taking too long. The recording is saved.",
                requestID: requestID, retryable: true
            ), at: self.now()))
            self.hubModel.reloadHistory()
        }

        inFlight = Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await coordinator.processRecording(
                    requestID: Self.key(requestID),
                    audioURL: audioURL,
                    source: .macDictation,
                    durationMS: max(200, durationMS),
                    context: context,
                    toneOverrideID: style,
                    saveToNotes: saveToNotes,
                    activeStreamer: streamer
                )
                let response = PersonalFlowCore.DictateResponse(
                    requestID: requestID,
                    text: res.text,
                    rawText: res.rawText,
                    polished: res.polished
                )
                guard !Task.isCancelled else { return }
                self.deadlineWork?.cancel()
                FlowLog.measurement("dictation.answer_ms", requestID: requestID, value: Int((self.now() - self.submittedAt) * 1000))
                self.send(.responseReceived(requestID: requestID, response: response, at: self.now()))
                // An answer that came after its dictation was cancelled was not used, so it has nothing to say.
                if self.machine.lastDictation?.requestID == requestID, let notice = self.coordinator.notice(for: res) { self.pill.addNotice(notice) }
                self.hubModel.reloadHistory()
            } catch is CancellationError {
                guard !Task.isCancelled else { return }
                self.deadlineWork?.cancel()
                let error = DictationError(code: .cancelled, message: "Dictation was cancelled.",
                                           requestID: requestID, retryable: false)
                self.send(.requestFailed(requestID: requestID, error: error, at: self.now()))
            } catch {
                guard !Task.isCancelled else { return }
                self.deadlineWork?.cancel()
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
                let refusal = self.microphoneInUse
                    ?? (FlowGate.mayStartCommand(dictationBusy: self.machine.isBusy) ? nil : FlowGate.commandBusyMessage)
                    ?? (self.voice.isBusy ? FlowGate.dictationBusyMessage : nil)
                if let refusal {
                    self.sendCommand(.escPressed(at: self.now()))
                    self.pill.showNotice(refusal)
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
            pill.showProcessing(state == .working ? "Rewriting…" : "Reading selection…")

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
            finalizeCommandRecording(requestID)

        case .submit(let requestID, let selection):
            submitCommand(requestID, selection: selection)

        case .cancelInFlight:
            commandDeadlineWork?.cancel()
            commandInFlight?.cancel()
            commandInFlight = nil

        case .deleteRecording(let requestID):
            holdTimerWork?.cancel()
            commandMaxDurationWork?.cancel()
            stopPillMeter()
            selectionReader.cancel()
            capturedCommandSelection = nil
            dropCommandAudio(requestID)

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
                pill.showToast(SelectionCapturePolicy.message(for: refusal), isError: true, duration: 5)
            } else if let commandNotice {
                pill.showToast(commandNotice, isError: true, duration: 5)
            } else {
                pill.hide()
            }
            commandNotice = nil

        case .presentError(let error):
            stopPillMeter()
            pill.showToast(error.message, isError: true, duration: 3.5)

        case .notify(let message):
            pill.showNotice(message)
        }
    }

    private func dropCommandAudio(_ requestID: UUID) {
        closeCommandStream(requestID)
        recorder.discard(requestID: requestID)
        try? FileManager.default.removeItem(at: commandURL(requestID))
    }

    private var commandSelectionPreview: String {
        String((capturedCommandSelection ?? "").prefix(40)).replacingOccurrences(of: "\n", with: " ")
    }

    private func captureSelectionForCommand(_ requestID: UUID) {
        editWatcher.cancel()
        commandBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        capturedCommandSelection = nil
        paster.settlePendingRestore(requestID: requestID)
        selectionReader.read { [weak self] outcome in
            guard let self else { return }
            if case .text(let text) = outcome {
                self.capturedCommandSelection = text
            }
            self.sendCommand(.selectionCaptured(requestID: requestID, outcome: outcome, at: self.now()))
        }
    }

    private func startCommandRecording(_ requestID: UUID) {
        commandStartTime = Date()
        pill.updateLiveTranscript("")
        let relay = ChunkRelay()
        do {
            try recorder.start(requestID: requestID, url: commandURL(requestID)) { relay.enqueue($0) }
        } catch {
            sendCommandLater(.audioFailed(requestID: requestID, error: Self.startFailure(error, requestID), at: now()))
            return
        }
        soundCues.play(.start)
        startPillMeter(isCommand: true)
        updateCommandPill(elapsed: 0)

        let streamer = coordinator.startStreamingSession(keepsEveryVoice: true) { [weak self] partial in
            Task { @MainActor in
                guard let self, self.commandStream?.requestID == requestID else { return }
                self.pill.updateLiveTranscript(partial)
            }
        }
        commandStream = streamer.map { LiveStream(requestID: requestID, streamer: $0) }
        relay.connect(streamer)
    }

    private func updateCommandPill(elapsed: Int) {
        pill.showCommandRecording(
            appLabel: NSWorkspace.shared.frontmostApplication?.localizedName ?? "",
            selectionPreview: commandSelectionPreview,
            elapsedSeconds: elapsed,
            maxSeconds: Int(commandMachine.timing.maxRecordingSeconds),
            trouble: recorder.trouble
        )
    }

    private func finalizeCommandRecording(_ requestID: UUID) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.releaseTail)
            guard let self, case .finalizing(let current, _) = self.commandMachine.state, current == requestID else { return }
            let result = self.recorder.stopAndFinalize(requestID: requestID)
            self.soundCues.play(.stop)
            switch result {
            case .success:
                self.sendCommand(.audioReady(requestID: requestID, at: self.now()))
            case .failure:
                // An instruction that is missing words could change the text in the wrong way.
                self.sendCommand(.audioFailed(requestID: requestID, error: DictationError(
                    code: .audioCorrupt, message: "The microphone cut out. Nothing was changed.",
                    requestID: requestID, retryable: false
                ), at: self.now()))
            }
        }
    }

    private func submitCommand(_ requestID: UUID, selection: String) {
        commandInFlight?.cancel()
        let audioURL = commandURL(requestID)
        let streamer = commandStream?.requestID == requestID ? commandStream?.streamer : nil
        commandStream = nil
        commandDeadlineWork?.cancel()
        commandDeadlineWork = schedule(at: now() + DictationCoordinator.commandTimeLimit) { [weak self] in
            guard let self, self.commandMachine.currentRequestID == requestID else { return }
            self.commandInFlight?.cancel()
            self.commandInFlight = nil
            self.sendCommand(.requestFailed(requestID: requestID, error: DictationError(
                code: .busyTimeout, message: "The rewrite took too long. Nothing was changed.",
                requestID: requestID, retryable: false
            ), at: self.now()))
        }
        commandInFlight = Task { [weak self] in
            defer { try? FileManager.default.removeItem(at: audioURL) }
            guard let self else { return }
            defer { if !Task.isCancelled { self.commandDeadlineWork?.cancel() } }
            do {
                let res = try await coordinator.processCommand(
                    requestID: Self.key(requestID),
                    audioURL: audioURL,
                    selectionText: selection,
                    context: FieldContext(appName: NSWorkspace.shared.frontmostApplication?.localizedName ?? "", bundleID: commandBundleID ?? ""),
                    activeStreamer: streamer
                )
                guard !Task.isCancelled else { return }
                defer { self.hubModel.reloadHistory() }
                if res.verdict.ok {
                    self.commandNotice = res.unchanged ? nil : res.notice
                    let resp = CommandResponse(
                        requestID: requestID,
                        rewrittenText: res.rewrittenText,
                        unchanged: res.unchanged
                    )
                    self.sendCommand(.responseReceived(requestID: requestID, response: resp, at: self.now()))
                } else {
                    self.sendCommand(.requestFailed(requestID: requestID, error: DictationError(code: .commandRejected, message: res.verdict.message ?? "Rewrite rejected", requestID: requestID, retryable: false), at: self.now()))
                }
            } catch is CancellationError {
                guard !Task.isCancelled else { return }
                let error = DictationError(code: .cancelled, message: "Voice edit was cancelled.",
                                           requestID: requestID, retryable: false)
                self.sendCommand(.requestFailed(requestID: requestID, error: error, at: self.now()))
            } catch {
                guard !Task.isCancelled else { return }
                let failure = DictationError.processingFailure(error, requestID: requestID)
                self.sendCommand(.requestFailed(requestID: requestID, error: failure, at: self.now()))
            }
        }
    }

    /// Opens the wand beside the selected text. Nothing is read before the shortcut, the menu, the tap or the pill
    /// asks for it, and nothing is sent before a style is chosen. A tap with nothing selected stays silent.
    /// `captured` is the text a voice edit already took from an app that does not show its selection.
    private func beginTransform(byTap: Bool = false, captured: String? = nil) {
        let isBusy = microphoneInUse != nil || recorder.isRecording || machine.isBusy || commandMachine.isBusy || voice.isBusy
            || transformSession != nil
        let secureInput = IsSecureEventInputEnabled()
        let isPasswordApp = AXContextReader.isPrivate(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        // Read without ⌘C: only a selection that can be checked again may be replaced.
        let focus = isBusy || secureInput || isPasswordApp ? nil : TransformFocus.current()
        let live = focus == nil ? nil : selectionReader.currentAccessibilitySelection().flatMap { $0.isEmpty ? nil : $0 }
        switch TransformCommandPolicy.opening(byTap: byTap, isBusy: isBusy, secureInput: secureInput, isPasswordApp: isPasswordApp,
                                              selected: live ?? captured) {
        case .stayQuiet: return
        case .askForSelection: return pill.showToast("Select text in an editable field first.", isError: true)
        case .open: break
        }
        let session = UUID()
        transformSession = session
        transformFocus = live == nil ? nil : focus
        transformCanReplace = live != nil && focus?.isEditable == true
        transformOriginal = live ?? captured
        paster.settlePendingRestore(requestID: session)
        offerTransforms(near: transformFocus?.selectionFrame() ?? CGRect(origin: NSEvent.mouseLocation, size: CGSize(width: 1, height: 1)))
    }

    private func offerTransforms(near frame: CGRect? = nil) {
        guard transformSession != nil else { return }
        transformResult = nil
        transformStyle = nil
        // The styles need a writing service. Clean up does not.
        transformPanel.choose(hubModel.config.hasWritingService ? database.rewriteStyles() : [],
                              last: UserDefaults.standard.string(forKey: Self.lastStyleKey), near: frame)
    }

    /// The style whose result was used last on this Mac. Return picks it.
    private static let lastStyleKey = "lastRewriteStyle"

    private func transformStillStands() -> Bool {
        TransformCommandPolicy.canApply(secureInput: IsSecureEventInputEnabled(), sameFocus: transformFocus?.matchesCurrent() == true,
                                        original: transformOriginal, selected: selectionReader.currentAccessibilitySelection())
    }

    /// On this Mac, and at once when the whole change can be seen at a glance. Longer text is shown first.
    private func cleanUpTransform() {
        guard transformSession != nil, let original = transformOriginal, transformTask == nil else { return }
        let cleaned = MacCleanup.clean(original, protected: Set(database.listVocabulary().map { $0.correct.lowercased() }))
        guard cleaned != original, !cleaned.isEmpty else { return transformPanel.say("Already clean.") }
        transformResult = cleaned
        transformStyle = nil
        if transformCanReplace, max(original.utf16.count, cleaned.utf16.count) <= TransformCommandPolicy.seenAtAGlance {
            applyTransform()
        } else {
            transformPanel.review(original: original, result: cleaned, note: "Cleaned up on this Mac.", canReplace: transformCanReplace)
        }
    }

    private func runTransform(_ style: ToneProfile) {
        guard let session = transformSession, let original = transformOriginal, transformTask == nil else { return }
        transformPanel.wait(for: style.name)
        transformStyle = style
        transformTask = Task { [weak self] in
            guard let self else { return }
            // The other app gets the keys back on the next turn. A changed selection must never be sent.
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, transformSession == session else { return }
            guard transformFocus == nil || transformStillStands() else {
                cancelTransform()
                pill.showToast("Selection changed or could not be verified. Nothing was sent.", isError: true)
                return
            }
            do {
                let result = try await coordinator.rewriteSelection(
                    selection: LocalCleanup.forRewriting(original), style: style, isShownFirst: true
                )
                guard !Task.isCancelled, transformSession == session else { return }
                transformTask = nil
                hubModel.reloadHistory()
                guard result.verdict.ok else {
                    return sayAfterWaiting(result.verdict.message ?? "The rewrite could not be checked, so your text was left alone.")
                }
                guard result.rewrittenText != original else {
                    return sayAfterWaiting("No changes suggested. Try another style.")
                }
                transformResult = result.rewrittenText
                let note = "By your writing service." + (style.mayAddWords ? " May add words." : "")
                // Work may have gone on elsewhere meanwhile. Then the result must not take the keys.
                if transformFocus != nil, !transformStillStands() {
                    offerCopy(note + " The selection changed, so it can only be copied.")
                } else {
                    transformPanel.review(original: original, result: result.rewrittenText, note: note, canReplace: transformCanReplace,
                                          takesKeys: transformFocus != nil)
                }
            } catch {
                guard !Task.isCancelled, transformSession == session else { return }
                transformTask = nil
                sayAfterWaiting("Writing service unavailable. Clean up still works on this Mac.")
            }
        }
    }

    private func sayAfterWaiting(_ message: String) {
        transformStyle = nil
        guard transformFocus == nil || transformStillStands() else {
            cancelTransform()
            return pill.showToast(message, isError: true)
        }
        // Text from an app that hides its selection cannot be checked, so the person may be typing elsewhere by now.
        transformPanel.say(message, takesKeys: transformFocus != nil)
    }

    /// The result stays in view, without the keys, when it can no longer go where it belongs.
    private func offerCopy(_ note: String) {
        guard let original = transformOriginal, let result = transformResult else { return }
        transformCanReplace = false
        transformPanel.review(original: original, result: result, note: note, canReplace: false, takesKeys: false,
                              offersOthers: false)
    }

    private func applyTransform() {
        guard let session = transformSession, let original = transformOriginal, transformTask == nil,
              let result = transformResult else { return }
        if let transformStyle { UserDefaults.standard.set(transformStyle.id, forKey: Self.lastStyleKey) }
        guard transformCanReplace, let focus = transformFocus else {
            hubModel.copyText(result)
            cancelTransform()
            return pill.showToast("Copied.", duration: 2)
        }
        transformPanel.close()
        // Closing the nonactivating panel can restore the target's focus on the next turn.
        transformTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, !Task.isCancelled, transformSession == session else { return }
            transformTask = nil
            guard transformStillStands() else {
                return offerCopy("The selection changed, so nothing was replaced.")
            }
            let outcome = paster.replaceSelection(text: result, requestID: session,
                capturedInBundleID: focus.bundleID, selectionNow: selectionReader.currentAccessibilitySelection(), selectionAtCapture: original)
            cancelTransform()
            if case .replace = outcome {
                pill.showToast("Replaced. Use Undo to bring your words back.", duration: 3)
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
        transformStyle = nil
        transformCanReplace = false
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
                    self.updateCommandPill(elapsed: elapsed)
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

    private func refreshCaptureStyle() {
        captureStyle = database.resolveTone(forBundleID: captureContext.bundleID, overrideToneID: pick.id) ?? captureStyle
        let suited = captureStyle.tuning.flatMap { kind in database.listTones().first { $0.id == kind } }
        pill.setStyles(database.pickerStyles(current: captureStyle.id), selected: captureStyle.id,
                       tuned: suited.map { .init(app: captureContext.appName, style: $0.name) },
                       defaultID: database.resolveTone(forBundleID: captureContext.bundleID, overrideToneID: nil)?.id ?? captureStyle.id)
        if case .recording(_, let mode, _) = machine.state { updateRecordingPill(isHandsFree: mode == .handsFree) }
    }

    /// Gives one app a style of its own.
    private func useStyle(_ id: String, inApp bundleID: String, named name: String) {
        do {
            try database.setAppStyle(id, forBundleID: bundleID, named: name)
            hubModel.appMappings = database.listAppToneMappings()
            coordinator.triggerBackgroundSync()
        } catch { pill.showNotice("The style could not be saved.") }
    }

    /// In an app that has a style of its own, that style changes. Everywhere else it is the Mac's default.
    private func setDefaultStyle(_ id: String) {
        do {
            if var app = database.listAppToneMappings().first(where: { $0.bundleID.caseInsensitiveCompare(captureContext.bundleID) == .orderedSame }) {
                app.toneID = id
                app.updatedAt = Date()
                try database.upsertAppToneMapping(app)
            } else {
                try database.setDefaultStyle(id, for: .mac)
            }
            coordinator.triggerBackgroundSync()
        } catch { pill.showNotice("The style could not be saved.") }
        refreshCaptureStyle()
    }

    private func updateRecordingPill(isHandsFree: Bool) {
        let elapsed = Int(Date().timeIntervalSince(captureStartTime ?? Date()))
        let copying = !captureSaveToNotes && captureContext.isEditableField && IsSecureEventInputEnabled()
        pill.showRecording(
            isHandsFree: isHandsFree,
            appLabel: captureContext.appName,
            toneName: captureStyle.name,
            micName: recorder.trouble ?? (copying ? "Secure Input is on. Clipboard only." : cachedMicRouteName),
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
                self.hotkeys.keepAlive(accessibilityGranted: current.accessibilityGranted)
                guard current != self.machine.permissions else { return }
                self.send(.permissionsChanged(current, at: self.now()))
                self.sendCommand(.permissionsChanged(current, at: self.now()))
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
        let status = commandMachine.isBusy || voice.isBusy ? .recording(.hold) : machine.menuStatus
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
    // Order: what state it is in, what needs fixing, the last dictation, new work, how it behaves, the window.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, key: String = "", enabled: Bool = true) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = action == nil ? nil : self
            item.isEnabled = enabled && action != nil
            menu.addItem(item)
            return item
        }
        let busy = meetingCapture.holdsMicrophone || machine.isBusy || commandMachine.isBusy || voice.isBusy

        // What needs fixing, only when something does.
        var problems: [NSMenuItem] = []
        if IsSecureEventInputEnabled() {
            problems.append(NSMenuItem(title: "Secure Input is on. Dictations will be copied.", action: nil, keyEquivalent: ""))
        }
        if let missing = machine.permissions.missing {
            let title = missing == .microphone ? "Allow Microphone Access…" : "Allow Accessibility Access…"
            problems.append(NSMenuItem(title: title, action: #selector(openPermissionSettings), keyEquivalent: ""))
        }
        if case .error(let code) = machine.menuStatus {
            let canRetry = machine.retryableRequestID != nil
            problems.append(NSMenuItem(title: canRetry ? "\(code.sentence) Retry" : code.sentence,
                                       action: canRetry ? #selector(retryMenu) : nil, keyEquivalent: ""))
        }

        // The same recordings that Home lists, unless the line above is about them already.
        let waiting = hubModel.records.waitingCount()
        if waiting > 0, problems.allSatisfy({ $0.action != #selector(retryMenu) }) {
            problems.append(NSMenuItem(title: waiting == 1 ? "1 Recording Needs Attention…" : "\(waiting) Recordings Need Attention…",
                                       action: #selector(openAttentionMenu), keyEquivalent: ""))
        }

        hubModel.lastSyncAt = database.getSetting("last_sync_at") ?? "Never"
        _ = add(HubAttention.statusLine(
            paused: hotkeys.isPaused, needsAttention: !problems.isEmpty, syncs: hubModel.config.hasSyncConfig,
            isSyncing: hubModel.isSyncing, syncFailed: hubModel.syncError != nil, lastSync: hubModel.lastSyncAt
        ), nil)
        for item in problems {
            item.target = item.action == nil ? nil : self
            item.isEnabled = item.action != nil
            menu.addItem(item)
        }
        menu.addItem(.separator())

        _ = add("Paste Last Dictation", #selector(pasteLastMenu), enabled: machine.lastDictation != nil && !machine.isBusy && !voice.isBusy)
        _ = add("Undo Last Quick Text", #selector(undoQuickTextMenu), enabled: quickText.canUndo)
        menu.addItem(.separator())

        _ = add("Record Quick Note", #selector(recordQuickNoteMenu), key: "n", enabled: !busy)
        _ = add("Clean Up or Rewrite Selection…", #selector(transformSelectionMenu), enabled: !busy && transformSession == nil)
        menu.addItem(.separator())

        menu.addItem(styleMenuItem())
        _ = add(hotkeys.isPaused ? "Resume Hotkeys" : "Pause Hotkeys", #selector(togglePauseHotkeys))
        menu.addItem(.separator())

        _ = add("Open Personal Flow…", #selector(openHubWindow), key: "o")
        _ = add("Quit", #selector(quitApp), key: "q")
    }

    @objc private func undoQuickTextMenu() {
        quickText.undoLast()
    }

    @objc private func openHubWindow() {
        hubWindow.show()
    }

    @objc private func openAttentionMenu() {
        hubWindow.show()
        hubModel.showAttention()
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
            voice.cancel()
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

    /// What a click in the Style menu sets.
    private enum StyleChoice {
        case standard(String), next(String?), app(AppToneMapping), appDefault(AppToneMapping)
    }

    /// The default style, one for the next dictation, and one for the app in front.
    private func styleMenuItem() -> NSMenuItem {
        let defaultID = database.defaultStyleID(for: .mac)
        let next = pick.id
        let app = NSWorkspace.shared.frontmostApplication
        let mapping = database.listAppToneMappings().first { $0.bundleID.caseInsensitiveCompare(app?.bundleIdentifier ?? "") == .orderedSame }

        func submenu(_ current: String?, none: (String, StyleChoice)? = nil, choice: (String) -> StyleChoice) -> NSMenu {
            let menu = NSMenu()
            func add(_ title: String, _ choice: StyleChoice, on: Bool, help: String? = nil) {
                let item = NSMenuItem(title: title, action: #selector(chooseStyle(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = choice
                item.state = on ? .on : .off
                item.toolTip = help
                menu.addItem(item)
            }
            if let none {
                add(none.0, none.1, on: current == nil)
                menu.addItem(.separator())
            }
            for style in database.pickerStyles(current: current) {
                add(style.name, choice(style.id), on: style.id == current, help: style.summary)
            }
            return menu
        }
        func item(_ title: String, _ submenu: NSMenu) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            return item
        }

        let menu = submenu(defaultID) { .standard($0) }
        menu.addItem(.separator())
        menu.addItem(item("Next Dictation Only", submenu(next, none: ("Use the Usual Style", .next(nil))) { .next($0) }))
        if let app, let bundleID = app.bundleIdentifier, bundleID != Bundle.main.bundleIdentifier, let name = app.localizedName {
            let own = mapping ?? AppToneMapping(bundleID: bundleID, appName: name, toneID: defaultID)
            func choice(_ id: String) -> StyleChoice {
                var changed = own
                changed.toneID = id
                return .app(changed)
            }
            let current = mapping.map(database.styleID(of:))
            let inApp = submenu(current, none: ("Use the Default", .appDefault(own)), choice: choice)
            // Automatic does not do what the suited style does, so say so and offer the style.
            if let kind = database.resolveTone(forBundleID: bundleID, overrideToneID: nil)?.tuning,
               let suited = database.listTones().first(where: { $0.id == kind }) {
                let offer = NSMenuItem(title: "Always Use \(suited.name) in \(name)", action: #selector(chooseStyle(_:)), keyEquivalent: "")
                offer.target = self
                offer.representedObject = choice(kind)
                offer.toolTip = suited.summary
                inApp.insertItem(NSMenuItem.sectionHeader(title: "Automatic Only Cleans Up"), at: 0)
                inApp.insertItem(offer, at: 1)
                inApp.insertItem(.separator(), at: 2)
            }
            menu.addItem(item("In \(name)", inApp))
        }
        menu.addItem(.separator())
        let listen = NSMenuItem(title: "Listen for “Structure Prompt:”", action: #selector(toggleStructurePrompt), keyEquivalent: "")
        listen.target = self
        listen.state = database.hearsStructurePrompt ? .on : .off
        listen.toolTip = "Say it first to write one dictation as an AI prompt."
        menu.addItem(listen)
        let edit = NSMenuItem(title: "Edit Styles…", action: #selector(editStyles), keyEquivalent: "")
        edit.target = self
        menu.addItem(edit)
        let name = database.listTones().first { $0.id == next ?? defaultID }?.name ?? captureStyle.name
        return item(next == nil ? "Style: \(name)" : "Style: \(name) (Next Only)", menu)
    }

    @objc private func chooseStyle(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? StyleChoice else { return }
        do {
            switch choice {
            case .standard(let id): try database.setDefaultStyle(id, for: .mac)
            case .next(let id): pick = StylePick(id: id)
            case .app(var mapping), .appDefault(var mapping):
                mapping.updatedAt = Date()
                if case .appDefault = choice { mapping.deletedAt = Date() } else { mapping.deletedAt = nil }
                try database.upsertAppToneMapping(mapping)
                hubModel.appMappings = database.listAppToneMappings()
                coordinator.triggerBackgroundSync()
            }
        } catch { pill.showNotice("The style could not be saved.") }
        if case .recording = machine.state { refreshCaptureStyle() }
    }

    @objc private func toggleStructurePrompt() {
        do { try database.setHearsStructurePrompt(!database.hearsStructurePrompt) } catch { pill.showNotice("The setting could not be saved.") }
    }

    @objc private func editStyles() {
        hubModel.libraryPage = .writing
        hubModel.selectedSection = .library
        hubWindow.show()
    }

    private func watchPasteForVocabulary(pastedText: String) {
        let mayRead: @MainActor () -> Bool = { [weak self] in
            self?.readsFields == true && !IsSecureEventInputEnabled()
                && !AXContextReader.isPrivate(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        }
        editWatcher.watchAfterPaste(pastedText: pastedText, mayRead: mayRead) { [weak self] wrong, correct in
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
                    self.pill.showToast("Added to your words", duration: 1.8)
                } else {
                    self.pill.showToast("Couldn’t save the word.", isError: true)
                }
            }
        }
    }

    @objc private func retryMenu() {
        guard !voice.isBusy else { return }
        send(.retryRequested(at: now()))
    }

    @objc private func pasteLastMenu() {
        guard !voice.isBusy else { return }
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
