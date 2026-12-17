#if DEBUG
import AppKit
import PersonalFlowContracts
import SwiftUI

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
        let coordinator = DictationCoordinator(database: db, vault: KeychainVault(readOnly: CloudConfig()))
        let model = HubModel(coordinator: coordinator, isPreview: true)
        let now = Date()
        for (index, text) in [
            "The workshop agenda is ready for review.",
            "Please send the revised project timeline before Friday.",
            "We can discuss the accessibility checklist at the next meeting."
        ].enumerated() {
            let date = now.addingTimeInterval(Double(-index * 3600))
            try db.upsertHistory(HistoryItem(source: .macDictation, state: .delivered,
                rawText: text, polishedText: text, deliveredText: text, appName: "Example Editor",
                durationMS: 5200, wordCount: text.split(separator: " ").count, pinned: index == 0, createdAt: date, updatedAt: date))
        }
        try db.upsertNote(QuickNote(title: "Workshop follow-up", body: "Review the agenda and share the updated timeline.", pinned: true))
        try db.upsertVocabulary(VocabEntry(wrong: "flow bar", correct: "FlowBar", starred: true))
        try db.upsertSnippet(SnippetEntry(trigger: "/agenda", expansion: "Here is the agenda for our workshop."))
        let archive = MeetingArchive(directory: root, profileID: UUID())
        try await archive.save(MeetingRecord(title: "Workshop planning", segments: [
            MeetingSegment(start: 0, end: 12, speaker: "Speaker 1", text: "Let us review the workshop agenda.")
        ]))
        model.stats = db.computeStats()
        model.history = db.listHistory(limit: 250)
        model.notes = db.listNotes()
        model.vocabulary = db.listVocabulary()
        model.snippets = db.listSnippets()
        model.tones = db.listTones()
        model.appMappings = db.listAppToneMappings()
        model.transforms = db.listTransforms()
        // MeetingsView refreshes the production recovery directory on appearance.
        // Use the mounted meeting library directly with the private preview archive.
        for size in [NSSize(width: 820, height: 560), NSSize(width: 980, height: 680)] {
            for section in HubModel.Section.allCases {
                model.selectedSection = section
                let view = NSHostingView(rootView: PreviewRoot(model: model, archive: archive, section: section).allowsHitTesting(false))
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                    styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                    backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.titlebarAppearsTransparent = true
                window.ignoresMouseEvents = true
                window.appearance = NSAppearance(named: size.width > 900 ? .aqua : .darkAqua)
                window.contentView = view
                view.frame = NSRect(origin: .zero, size: size)
                window.orderBack(nil)
                view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(450))
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure.bitmap }
                view.cacheDisplay(in: view.bounds, to: rep)
                guard let png = rep.representation(using: .png, properties: [:]) else { throw Failure.bitmap }
                let name = "\(Int(size.width))-\(section.rawValue.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "&", with: "and")).png"
                try png.write(to: output.appendingPathComponent(name), options: .withoutOverwriting)
                window.close()
            }
        }
    }

    private struct PreviewRoot: View {
        @Bindable var model: HubModel
        let archive: MeetingArchive
        let section: HubModel.Section

        var body: some View {
            if section == .meetings {
                NavigationSplitView {
                    List(HubModel.Section.allCases, selection: $model.selectedSection) { item in
                        Label(item.rawValue, systemImage: item.icon).tag(item)
                    }
                    .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 250)
                } detail: {
                    MeetingLibraryView(archive: archive, revision: 0, beforeDelete: { _ in }) {}
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.ultraThinMaterial)
                }
                .tint(.teal)
            } else {
                HubRootView(model: model, onSectionShown: nil)
            }
        }
    }
}
#endif
