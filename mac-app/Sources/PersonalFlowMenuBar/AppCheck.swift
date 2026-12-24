import AppKit
import AVFoundation
import os
import PersonalFlowContracts
import PersonalFlowCore
import Security

/// Explicit diagnostics for the signed executable. No hotkeys, user database or clipboard.
@MainActor
enum AppCheck: String {
    case hub = "--check-hub"
    case dictation = "--check-dictation"
    case styles = "--check-styles"

    enum Failure: String, Error {
        case storage, section, reopen, paste, configuration, audio, transcription, streaming, polish, styles
        case keys = "reading the saved keys without a password prompt"
    }

    func run() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        switch self {
        case .hub: try await checkHub(db)
        case .dictation: try await checkDictation(db)
        case .styles: try await checkStyles(db)
        }
    }

    private func checkHub(_ db: FlowDatabase) async throws {
        let vault = KeychainVault(readOnly: CloudConfig())
        let archive = MeetingArchive(directory: db.rootDirectory, profileID: UUID())
        let model = HubModel(coordinator: DictationCoordinator(database: db, vault: vault), archive: archive, isPreview: true)
        let records = model.records
        let hub = HubWindowController(model: model)
        var visible: HubModel.Section?
        hub.onSectionShown = { visible = $0 }
        try db.upsertHistory(HistoryItem(source: .macDictation, state: .delivered, deliveredText: "Example", wordCount: 1))
        model.reloadHistory()
        guard records.history.isEmpty else { throw Failure.storage }
        guard model.addVocabulary(wrong: "flow test", correct: "FlowTest"),
              model.saveSnippet(SnippetDraft(SnippetEntry(trigger: "insert test", expansion: "Sample"), isNew: true), overriding: false) == .saved,
              !model.addVocabulary(wrong: "missing spelling", correct: "   "),
              model.addVocabulary(wrong: " ", correct: "Alderwick"),
              model.addVocabulary(wrong: "", correct: "Alderwick"),
              model.vocabulary.count == 2,
              let personal = model.vocabulary.first(where: { $0.wrong.isEmpty && $0.correct == "Alderwick" })
        else { throw Failure.storage }
        records.remove(personal)
        records.commitDelete()
        guard model.vocabulary.count == 1, model.vocabulary.first?.correct == "FlowTest" else {
            throw Failure.storage
        }
        print("Word library passed spelling-only save, duplicate, removal and correction checks.")

        // A new note is saved once it has words, and an edit replaces it.
        records.newNote()
        guard case .note(let blank)? = records.opened else { throw Failure.storage }
        var first = records.draft(of: blank)
        first.edited.title = "Notebook"
        first.edited.body = "First draft"
        records.editNote(first)
        records.saveEverything()
        guard let original = records.notes.first, original.body == "First draft" else { throw Failure.storage }
        var revision = records.draft(of: original)
        revision.edited.body = "Revised"
        records.editNote(revision)
        records.saveEverything()
        guard records.notes.count == 1, let saved = records.notes.first, saved.body == "Revised",
              QuickNote.matching("notebook revised", in: records.notes).first == saved else { throw Failure.storage }
        // Words still being typed survive a pin.
        var inProgress = records.draft(of: saved)
        inProgress.edited.body = "Unsaved text stays in the editor"
        records.editNote(inProgress)
        records.togglePin(saved)
        guard let rebased = records.noteDrafts[saved.id], rebased.edited.pinned,
              rebased.edited.body == inProgress.edited.body else { throw Failure.storage }
        records.saveEverything()
        guard let pinned = records.notes.first, pinned.pinned, pinned.body == inProgress.edited.body else { throw Failure.storage }
        records.togglePin(pinned)
        guard let unpinned = records.notes.first, !unpinned.pinned else { throw Failure.storage }
        hub.show()
        defer { hub.window?.close() }
        guard records.history.count == 1, records.notes.first?.body == inProgress.edited.body, let term = model.vocabulary.first,
              let snippet = model.snippets.first else { throw Failure.storage }

        for section in HubModel.Section.allCases {
            model.selectedSection = section
            for _ in 0..<100 where visible != section { try await Task.sleep(for: .milliseconds(25)) }
            guard visible == section, let window = hub.window, window.isVisible,
                  let view = window.contentView else { throw Failure.section }
            view.layoutSubtreeIfNeeded()
            guard view.bounds.width >= 800, view.bounds.height >= 500 else { throw Failure.section }
            print("Hub displayed \(section.rawValue)")
        }
        // The old places open Records on the right kind.
        model.show(.notes)
        guard model.selectedSection == .records, records.rows.count == 1, records.rows.first?.id == .note(unpinned.id) else {
            throw Failure.section
        }
        model.show(.dictations)
        guard records.rows.count == 1, records.selection == nil else { throw Failure.section }
        hub.window?.close()
        try db.upsertHistory(HistoryItem(source: .iPhoneKeyboard, state: .delivered, wordCount: 2))
        model.reloadHistory()
        guard !model.isPresented, records.history.count == 1 else { throw Failure.reopen }
        // Delete can be undone until it is carried out.
        records.delete(.note(unpinned))
        guard records.pendingDelete != nil else { throw Failure.storage }
        records.undoDelete()
        guard records.notes.count == 1, records.pendingDelete == nil else { throw Failure.storage }
        records.delete(.note(unpinned))
        records.commitDelete()
        records.remove(term)
        records.delete(snippet)
        records.commitDelete()
        hub.show()
        guard hub.window?.isVisible == true, records.history.count == 2, records.notes.isEmpty, model.vocabulary.isEmpty,
              model.snippets.isEmpty else { throw Failure.reopen }
        print("Hub passed editing, pin persistence, draft retention, deletion with undo and reopen.")
        try checkPasteboard()
    }

    /// Verify a real text view can receive the text and the prior clipboard can be restored.
    /// This board is private to the check. No keystrokes are posted to other apps.
    private func checkPasteboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 80))
        field.isRichText = false
        board.clearContents()
        guard board.setString("Original", forType: .string) else { throw Failure.paste }
        let original = PasteboardIO.snapshot(board)
        board.clearContents()
        let phrase = "The blue notebook is on the table."
        guard board.setString(phrase, forType: .string) else { throw Failure.paste }
        let written = board.changeCount
        guard field.readSelection(from: board, type: .string), field.string == phrase,
              ClipboardRestorePolicy.decideRestore(saved: original, changeCountAfterOurWrite: written,
                                                    changeCountNow: board.changeCount) == .restore,
              PasteboardIO.write(original, to: board) == 1,
              board.string(forType: .string) == "Original" else { throw Failure.paste }
        print("Private text field insertion and clipboard restoration passed.")
    }

    // Only this explicit mode sends synthetic audio to the user's configured providers.
    private func checkDictation(_ db: FlowDatabase) async throws {
        var config = try KeychainVault().loadConfigOrThrow()
        config.githubToken = ""
        config.gistID = ""
        config.gistAESKeyBase64 = ""
        guard config.hasAnyTranscriptionKey, !config.hasSyncConfig else { throw Failure.configuration }
        let coordinator = DictationCoordinator(database: db, vault: KeychainVault(readOnly: config))
        let wav = db.rootDirectory.appendingPathComponent("check.wav")
        let pcm = try syntheticAudio(wav)
        let partials = OSAllocatedUnfairLock(initialState: 0)
        let streamer = coordinator.startStreamingSession { text in
            if !text.isEmpty { partials.withLock { $0 += 1 } }
        }
        defer { streamer?.cancel() }
        let duration = pcm.count / 32
        if let streamer {
            for start in stride(from: 0, to: pcm.count, by: 3_200) {
                let end = min(start + 3_200, pcm.count)
                streamer.enqueuePCM16_16kHz(pcm.subdata(in: start..<end))
                try await Task.sleep(for: .milliseconds((end - start) / 32))
            }
        }
        let stop = ProcessInfo.processInfo.systemUptime
        let result = try await coordinator.processRecording(
            audioURL: wav, source: .macDictation, durationMS: duration, activeStreamer: streamer
        )
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - stop) * 1_000)
        let model = result.item.asrModel ?? ""
        let live = model.hasSuffix("+realtime") || model.hasSuffix("+fullpass")
        let count = partials.withLock { $0 }
        let anchors = ["blue", "notebook", "table", "library", "friday"]
        let matched = anchors.allSatisfy {
            result.rawText.lowercased().contains($0) && result.text.lowercased().contains($0)
        }
        print("Audio \(duration) ms, live \(live), captions \(count), words matched \(matched)")
        print("After stop \(elapsed) ms, polished \(result.polished), polish \(result.item.polishMS) ms")
        guard matched, db.listHistory().first?.state == .delivered else { throw Failure.transcription }
        if streamer != nil && !live { throw Failure.streaming }
        if config.hasPolishKey && result.item.polishModel == nil { throw Failure.polish }
    }

    // Only this explicit mode sends made-up sentences to the user's writing service.
    private func checkStyles(_ db: FlowDatabase) async throws {
        let paths = CommandLine.arguments.dropFirst(2)
        guard paths.count == 2, let cases = paths.first, let report = paths.last else { throw Failure.styles }
        let check = try JSONDecoder().decode(StyleCheck.self, from: Data(contentsOf: URL(fileURLWithPath: cases)))
        // One read. If macOS would ask for a password it fails here instead, and nothing tries again.
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        guard var config = try? KeychainVault().loadConfigOrThrow() else { throw Failure.keys }
        config.githubToken = ""
        config.gistID = ""
        config.gistAESKeyBase64 = ""
        guard config.hasPolishKey, !config.hasSyncConfig else { throw Failure.configuration }
        let results = try await check.run(database: db, config: config)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(results).write(to: URL(fileURLWithPath: report))
        let summary = StyleCheck.summary(results)
        summary.lines.forEach { print($0) }
        guard summary.passed else { throw Failure.styles }
    }

    private func syntheticAudio(_ wav: URL) throws -> Data {
        let aiff = wav.deletingPathExtension().appendingPathExtension("aiff")
        let line = "The blue notebook is on the table. Please bring it to the library on Friday morning so we can finish reading the last chapter together."
        for (path, args) in [
            ("/usr/bin/say", ["-r", "165", "-o", aiff.path, line]),
            ("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff.path, wav.path])
        ] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw Failure.audio }
        }
        let file = try AVAudioFile(forReading: wav, commonFormat: .pcmFormatInt16, interleaved: true)
        guard file.length > 0, file.length < 480_000, file.processingFormat.sampleRate == 16_000,
              file.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw Failure.audio }
        try file.read(into: buffer)
        guard let samples = buffer.int16ChannelData?[0], buffer.frameLength > 0 else { throw Failure.audio }
        return Data(bytes: samples, count: Int(buffer.frameLength) * 2)
    }
}
