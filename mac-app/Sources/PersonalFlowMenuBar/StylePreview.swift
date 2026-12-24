#if DEBUG
import AppKit
import PersonalFlowContracts
import SwiftUI

/// Pictures of the style picker in the pill and of the style pages. Built-in example text only.
@MainActor
enum StylePreview {
    private enum Failure: Error { case arguments, bitmap }

    static func run(arguments: [String]) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                guard arguments.count == 3 else { throw Failure.arguments }
                let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
                try await render(to: output, prefix: "mac")
                // The rewriting styles that are not released yet.
                try await ToneProfile.$released.withValue(ToneProfile.rewriting) { try await render(to: output, prefix: "mac-all") }
                exit(EXIT_SUCCESS)
            } catch {
                print("Usage: --pf-preview-styles EXISTING_DIR")
                exit(EXIT_FAILURE)
            }
        }
        app.run()
        exit(EXIT_FAILURE)
    }

    private static func render(to output: URL, prefix: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let styles = db.listTones(), work = styles.first { $0.id == "work" }!, personal = styles.first { $0.id == "personal" }!
        let vault = KeychainVault(readOnly: CloudConfig(openAIKey: "fixture"))
        let records = RecordsModel(coordinator: DictationCoordinator(database: db, vault: vault), archive: MeetingArchive(directory: root, profileID: UUID()))

        func pill(_ mode: FlowPillModel.Mode, words: String = "", tuned: FlowPillModel.Tuned? = nil) -> some View {
            let model = FlowPillModel()
            model.mode = mode
            model.styles = styles
            model.tuned = tuned
            model.liveTranscript = words
            model.levels = (0..<22).map { 0.2 + 0.6 * abs(sin(Float($0) * 0.7)) }
            return FlowPillView(model: model).frame(width: 640, height: 190)
        }
        func recording(_ style: String, handsFree: Bool = false) -> FlowPillModel.Mode {
            .recording(isHandsFree: handsFree, appLabel: "Example Editor", toneName: style, micName: "Built-in Microphone",
                       elapsedSeconds: 7, maxSeconds: 1200)
        }
        func panel(_ step: TransformPanelModel.Step, note: String = "", offered: [ToneProfile]? = nil, last: Bool = false) -> some View {
            let model = TransformPanelModel()
            model.styles = offered ?? db.rewriteStyles()
            model.step = step
            model.note = note
            if last { model.highlighted = 1 + (model.styles.firstIndex { $0.id == "email" } ?? 0) }
            return TransformPanelView(model: model).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        let messy = "hello  team,the hall opens at 9 on Friday.please bring the blue notebook"
        let written = "Good morning team. The hall opens at 9 on Friday. Please bring the blue notebook."
        let pillSize = NSSize(width: 640, height: 190)
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            try await save(panel(.choices), "\(prefix)-wand-list-\(look)", NSSize(width: 320, height: 420), dark, output)
            try await save(panel(.choices, last: true), "\(prefix)-wand-list-last-\(look)", NSSize(width: 320, height: 420), dark, output)
            try await save(panel(.result(original: messy, text: written, note: "By your writing service. The selection changed, so it can only be copied.",
                                         canReplace: false)), "\(prefix)-wand-result-copy-\(look)", NSSize(width: 440, height: 260), dark, output)
            try await save(panel(.choices, note: "Already clean.", offered: []), "\(prefix)-wand-only-clean-\(look)", NSSize(width: 320, height: 110), dark, output)
            try await save(panel(.writing(work.name)), "\(prefix)-wand-writing-\(look)", NSSize(width: 320, height: 100), dark, output)
            try await save(panel(.result(original: messy, text: written, note: "By your writing service.")),
                           "\(prefix)-wand-result-\(look)", NSSize(width: 440, height: 260), dark, output)
            try await save(panel(.result(original: String(repeating: messy + " ", count: 12), text: String(repeating: written + " ", count: 12),
                                         note: "By your writing service. May add words.")),
                           "\(prefix)-wand-result-long-\(look)", NSSize(width: 440, height: 480), dark, output)
            try await save(pill(.commandRecording(appLabel: "Example Editor", selectionPreview: "hello team, the hall opens", elapsedSeconds: 3,
                                                  maxSeconds: 1200, trouble: nil)), "\(prefix)-pill-wand-\(look)", pillSize, dark, output)
            try await save(pill(recording("Automatic")), "\(prefix)-pill-\(look)", pillSize, dark, output)
            try await save(pill(recording("Automatic", handsFree: true), tuned: .init(app: "Microsoft Outlook", style: "Email")),
                           "\(prefix)-pill-tuned-\(look)", pillSize, dark, output)
            try await save(pill(recording(work.name, handsFree: true), words: "Please send the blue folder to Dana before noon"),
                           "\(prefix)-pill-words-\(look)", pillSize, dark, output)
            try await save(pill(.toast(message: "Kept your words. \(personal.name) changed a number.", actionTitle: nil, isError: true)),
                           "\(prefix)-pill-refused-\(look)", pillSize, dark, output)
            try await save(List { StyleSections(model: records, styles: styles, delete: { _ in }) { _ in } }.listStyle(.inset), "\(prefix)-styles-\(look)", NSSize(width: 620, height: 720), dark, output)
            try await save(StyleEditorView(draft: .constant(StyleDraft(work)), saved: nil,
                                               save: { _, _ in .saved }, delete: { _ in }, close: {}).formStyle(.grouped),
                           "\(prefix)-style-edit-\(look)", NSSize(width: 480, height: 560), dark, output)
        }
    }

    private static func save(_ content: some View, _ name: String, _ size: NSSize, _ dark: Bool, _ output: URL) async throws {
        let view = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure.bitmap }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw Failure.bitmap }
        try png.write(to: output.appendingPathComponent(name + ".png"))
    }
}
#endif
