#if DEBUG
import AppKit
import PersonalFlowContracts
import PersonalFlowCore
import SwiftUI

/// Draws the window's pages into pictures, from made-up records in a folder of its own.
@MainActor
enum HubPreview {
    private enum Failure: Error { case arguments, bitmap }

    static func run(arguments: [String]) -> Never {
        guard let index = arguments.firstIndex(of: "--pf-preview-hub"),
              arguments.count == index + 2, index == 1,
              !arguments[index + 1].isEmpty else {
            print("Usage: --pf-preview-hub OUTPUT_DIR")
            exit(EXIT_FAILURE)
        }
        let output = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try await render(output: output)
                exit(EXIT_SUCCESS)
            } catch {
                print("Hub preview failed.")
                exit(EXIT_FAILURE)
            }
        }
        app.run()
        exit(EXIT_FAILURE)
    }

    private static func render(output: URL) async throws {
        let files = FileManager.default
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: output.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw Failure.arguments
        }
        let root = files.temporaryDirectory.appendingPathComponent("pf-hub-preview-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let coordinator = DictationCoordinator(database: db, vault: KeychainVault(readOnly: CloudConfig(openAIKey: "fixture")))
        let archive = MeetingArchive(directory: root, profileID: UUID())
        let model = HubModel(coordinator: coordinator, archive: archive, isPreview: true)
        let records = model.records
        let now = Date()
        var dictation: HistoryItem?
        for (index, text) in [
            "The workshop agenda is ready for review.",
            "Please send the revised project timeline before Friday.",
            "We can discuss the accessibility checklist at the next meeting.",
            "The blue notebook is on the kitchen table.",
            "Let us meet at noon by the fountain."
        ].enumerated() {
            let date = now.addingTimeInterval(Double(-index * 5400 - 600))
            let item = HistoryItem(source: index == 1 ? .iPhoneKeyboard : .macDictation, state: .delivered,
                rawText: "um " + text.lowercased(), polishedText: text, deliveredText: text, appName: index == 1 ? nil : "Example Editor",
                durationMS: 5200, wordCount: text.split(separator: " ").count, createdAt: date, updatedAt: date)
            try db.upsertHistory(item)
            if index == 0 { dictation = item }
        }
        for day in 1..<6 {
            let date = now.addingTimeInterval(Double(-day * 86400))
            for count in 0..<(day * 2 % 5 + 1) {
                let text = "The soup needs more salt and a little lemon. Item \(day * 10 + count)."
                try db.upsertHistory(HistoryItem(source: .macDictation, state: .delivered, rawText: text, polishedText: text,
                    deliveredText: text, appName: "Example Editor", durationMS: 4000, wordCount: 11,
                    createdAt: date.addingTimeInterval(Double(-count * 300)), updatedAt: date))
            }
        }
        let waiting = now.addingTimeInterval(-7200)
        try db.upsertHistory(HistoryItem(source: .macDictation, state: .failedRetryable, audioRelPath: "sample.wav",
            errorCode: "network_unreachable", errorMessage: "Could not reach OpenAI. The recording is saved, so you can retry.",
            durationMS: 6000, createdAt: waiting, updatedAt: waiting))
        let note = QuickNote(title: "Workshop follow-up", body: "Review the agenda and share the updated timeline.", pinned: true)
        try db.upsertNote(note)
        try db.upsertNote(QuickNote(title: "Shelf sizes", body: "Two boards at 80 cm and one at 60 cm. Ask about the oak finish."))
        try db.upsertVocabulary(VocabEntry(wrong: "flow bar", correct: "FlowBar", starred: true))
        try db.upsertVocabulary(VocabEntry(wrong: "", correct: "Wrenfield"))
        try db.upsertSnippet(SnippetEntry(trigger: "/agenda", expansion: "Here is the agenda for our workshop."))
        let meeting = MeetingRecord(title: "Workshop planning", segments: [
            MeetingSegment(start: 0, end: 55, speaker: "Speaker 1", text: "Let us review the workshop agenda."),
            MeetingSegment(start: 60, end: 115, speaker: "Speaker 2", text: "We decided to move the workshop to the larger room."),
            MeetingSegment(start: 120, end: 175, speaker: "Speaker 1", text: "Action item: Robin will send the room plan by Friday.")
        ])
        try await archive.save(meeting)
        model.willShow()
        await records.reloadMeetings()

        let scenes: [(String, @MainActor () -> Void)] = [
            // First, and not loaded beforehand, so the picture shows whether the page loads its own numbers.
            ("Insights", { model.selectedSection = .insights }),
            ("Home", { model.selectedSection = .home }),
            ("Records", {
                model.show(.all)
                if let dictation { records.open(.dictation(dictation.id)) }
            }),
            ("Records-Notes", {
                model.show(.notes)
                records.open(.note(note.id))
            }),
            ("Records-Dictations-waiting", {
                model.showAttention()
            }),
            ("Records-Meetings", {
                model.show(.meetings)
                records.open(.meeting(meeting.id))
            }),
            ("Records-search", {
                model.show(.all)
                records.query = "workshop agenda"
            }),
            ("Records-nothing-open", { model.show(.all) }),
            ("Library-Words", { model.selectedSection = .library; model.libraryPage = .words }),
            ("Library-Snippets", { model.libraryPage = .snippets }),
            ("Library-Writing", { model.libraryPage = .writing }),
            ("Settings-Dictation", { model.showSettings(.dictation) }),
            ("Settings-Dictation-click", {
                model.bindings.clickToDictate = .middleButton
                model.bindings.controlMac = .keys(KeyChord(keyCode: 105))
            }),
            ("Settings-Providers", { model.showSettings(.providers) }),
            ("Settings-Devices", { model.showSettings(.devices) }),
            ("Settings-Privacy", { model.showSettings(.privacy) })
        ]
        for size in [NSSize(width: 820, height: 560), NSSize(width: 980, height: 680)] {
            for (name, arrange) in scenes {
                arrange()
                let view = NSHostingView(rootView: HubRootView(model: model, onSectionShown: nil).allowsHitTesting(false))
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                    styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                    backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.titlebarAppearsTransparent = true
                window.ignoresMouseEvents = true
                // The app draws in the Mac's own appearance. With only the window changed, menu buttons keep the
                // words of the Mac's appearance on the other one's background, white on white in the evening.
                NSApp.appearance = NSAppearance(named: size.width > 900 ? .aqua : .darkAqua)
                window.contentView = view
                view.frame = NSRect(origin: .zero, size: size)
                window.orderBack(nil)
                view.layoutSubtreeIfNeeded()
                if name == "Insights", size.width < 900 {
                    let start = Date()
                    for _ in 0..<100 where model.insights.current == nil { try await Task.sleep(for: .milliseconds(100)) }
                    print(model.insights.current == nil
                        ? "Insights did not load its numbers in 10 seconds."
                        : "Insights loaded its own numbers after \(Int(Date().timeIntervalSince(start) * 1000)) ms.")
                }
                try await Task.sleep(for: .milliseconds(700))
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure.bitmap }
                view.cacheDisplay(in: view.bounds, to: rep)
                guard let png = rep.representation(using: .png, properties: [:]) else { throw Failure.bitmap }
                try png.write(to: output.appendingPathComponent("\(Int(size.width))-\(name).png"), options: .withoutOverwriting)
                window.close()
            }
        }
        try drawPill(to: output)
    }

    /// The pill for a dictation and for a command, one under the other, because they must not be mistaken.
    private static func drawPill(to output: URL) throws {
        let modes: [FlowPillModel.Mode] = [
            .recording(isHandsFree: true, appLabel: "Example Editor", toneName: "Verbatim", micName: "Microphone", elapsedSeconds: 4, maxSeconds: 1200),
            .control(appLabel: "Example Editor", question: nil),
            .control(appLabel: "Example Mail", question: "Click “Send” in Example Mail?"),
            .control(appLabel: "Terminal", question: "Type “a longer sentence that was said for the terminal and goes on until it reaches the limit of a hundred…” in Terminal?")
        ]
        let models = modes.map { mode in
            let model = FlowPillModel()
            model.mode = mode
            return model
        }
        let pills = VStack(spacing: 16) {
            ForEach(models.indices, id: \.self) { FlowPillView(model: models[$0]) }
        }
        let view = NSHostingView(rootView: pills.padding(24).background(Color(white: 0.75)))
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure.bitmap }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw Failure.bitmap }
        try png.write(to: output.appendingPathComponent("Pill.png"), options: .withoutOverwriting)
    }
}
#endif
