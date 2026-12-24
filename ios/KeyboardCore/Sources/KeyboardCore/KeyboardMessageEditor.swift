#if canImport(UIKit)
import Observation
import PersonalFlowContracts
import SwiftUI

@MainActor @Observable
final class KeyboardMessageEditor {
    private(set) var source: MessageEdit?
    private(set) var proposed: String?
    private(set) var busy = false
    private(set) var showingPanel = false
    private(set) var invalid = false
    private(set) var feedback = ""
    private(set) var undo: MessageEdit.Undo?
    @ObservationIgnored private var job: Task<Void, Never>?

    func begin(_ input: MessageEdit?, present: Bool) {
        close()
        guard let input else {
            feedback = "Select the text to edit, up to 12,000 characters."
            return
        }
        source = input
        showingPanel = present
    }

    func close() {
        job?.cancel()
        job = nil
        source = nil
        busy = false
        invalid = false
        proposed = nil
        showingPanel = false
        feedback = ""
    }

    func dismissUndo() {
        undo = nil
        feedback = ""
    }

    func invalidate() {
        guard source != nil else { return }
        job?.cancel()
        job = nil
        busy = false
        proposed = nil
        invalid = true
        source = nil
        feedback = "The text changed. Select it again."
    }

    func restoreFailed() {
        feedback = "Select the edited text to undo."
    }

    func restored() {
        dismissUndo()
        close()
    }

    func committed(_ input: MessageEdit, replacement: String) {
        close()
        undo = input.undo(for: replacement)
    }

    func compareAgain() {
        proposed = nil
        feedback = ""
    }

    func run(_ action: QuickTextEdit, protected: Set<String>, level: CorrectionLevel,
             isCurrent: @escaping @MainActor () -> Bool,
             apply: @escaping @MainActor () -> Void) {
        guard !busy, !invalid, let input = source else { return }
        busy = true
        proposed = nil
        feedback = ""
        let text = input.text
        job = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                action.apply(to: text, protected: protected, level: level)
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            self.busy = false
            self.job = nil
            guard isCurrent() else { self.invalidate(); return }
            guard !result.isEmpty, result != text else {
                self.feedback = action == .cleanUp ? "Already clean." : "Select two or more items or sentences."
                if !self.showingPanel { self.source = nil }
                return
            }
            self.proposed = result
            if input.requiresPreview(for: result) {
                self.showingPanel = true
            } else {
                apply()
            }
        }
    }

    func request(_ style: ToneProfile, using dictation: KeyboardDictation,
                 isCurrent: @escaping @MainActor () -> Bool) {
        guard let input = source, !invalid, !busy else { return }
        guard dictation.canRewrite, isCurrent() else { invalidate(); return }
        busy = true
        proposed = nil
        feedback = ""
        job = Task { [weak self] in
            do {
                let output = try await dictation.rewrite(input.text, style: style)
                guard !Task.isCancelled, let self else { return }
                guard isCurrent() else { self.invalidate(); return }
                if !output.verdict.ok {
                    self.feedback = output.verdict.message ?? "The rewrite could not be checked, so your text was left alone."
                } else if output.unchanged || output.rewrittenText.isEmpty {
                    self.feedback = "No changes suggested. Try another style."
                } else {
                    self.proposed = output.rewrittenText
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.feedback = "Writing service unavailable. Clean up and Format still work on this phone."
            }
            self?.busy = false
            self?.job = nil
        }
    }
}

/// Top-level local actions stay available even if the speech service is offline.
struct QuickEditButtons: View {
    var compact = false
    let clean: () -> Void
    let format: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    private func control(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(KeyboardPalette.accent(scheme))
                if !compact && !typeSize.isAccessibilitySize {
                    Text(title).font(.system(size: 15, weight: .medium)).lineLimit(1).minimumScaleFactor(0.80)
                }
            }
            .frame(minWidth: 44, maxWidth: compact ? 44 : .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }

    var body: some View {
        HStack(spacing: 0) {
            control("Clean up", icon: "wand.and.stars", action: clean)
            if !compact { Divider().frame(height: 22) }
            control("Format", icon: "list.bullet", action: format)
        }
    }
}

struct MessageEditPanel: View {
    let editor: KeyboardMessageEditor
    /// Empty when nothing may be sent.
    let styles: [ToneProfile]
    let run: (QuickTextEdit) -> Void
    let rewrite: (ToneProfile) -> Void
    let apply: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.keyboardArrangement) private var arrangement

    var body: some View {
        Group {
            if arrangement == .standard { panel } else { openPanel }
        }
        .padding(.bottom, 6)
        .tint(KeyboardPalette.accent(scheme))
    }

    private var showsChoices: Bool { editor.proposed == nil && !editor.busy && !editor.invalid }

    private var title: some View {
        Text(editor.proposed == nil ? "Format" : "Preview")
            .font(.headline).accessibilityAddTraits(.isHeader)
    }

    private var closeButton: some View {
        Button(editor.busy ? "Cancel" : "Close", action: editor.close)
            .frame(minWidth: 56, minHeight: 44)
    }

    /// The original is on the left and the result on the right, or the choices are shared by both sides.
    private var openPanel: some View {
        FoldSides(.panel) {
            VStack(alignment: .leading, spacing: 8) {
                title.frame(minHeight: 44)
                status
                if editor.proposed != nil {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Original").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            Text(editor.source?.text ?? "")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if editor.source?.needsSelection != true { backButton }
                } else if showsChoices {
                    ScrollView {
                        VStack(spacing: 8) {
                            format("Paragraphs", .paragraphs, "text.alignleft")
                            format("Bullets", .bullets, "list.bullet")
                            format("Numbered", .numbered, "list.number")
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack { Spacer(); closeButton }
                if let result = editor.proposed {
                    ScrollView { Text(result).frame(maxWidth: .infinity, alignment: .leading) }
                    if editor.source?.needsSelection == true { selectionHint } else { replaceButton }
                } else if showsChoices {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            format("Checklist", .checklist, "checklist")
                            format("Clean up", .cleanUp, "wand.and.stars")
                            if !styles.isEmpty { moreTools }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if editor.busy {
            ProgressView("Preparing edit…")
        } else if !editor.feedback.isEmpty {
            Text(editor.feedback).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var selectionHint: some View {
        Text("Select the full message to replace a long draft.").font(.footnote)
    }

    private var backButton: some View {
        Button("Back", action: editor.compareAgain).frame(minWidth: 60, minHeight: 44)
    }

    private var replaceButton: some View {
        Button("Replace text", action: apply)
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(.white)
            .background(KeyboardPalette.teal, in: RoundedRectangle(cornerRadius: 10))
    }

    private var moreTools: some View {
        DisclosureGroup("Rewrite in a style") {
            Text("Choosing a style sends this text to your configured writing service for a preview.")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(styles) { style in
                Button { rewrite(style) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(style.name)
                        if style.mayAddWords { Text("May add words").font(.footnote).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        }
        .frame(minHeight: 44)
    }

    private var panel: some View {
        VStack(spacing: 4) {
            HStack {
                title
                Spacer()
                closeButton
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    status
                    if let result = editor.proposed {
                        Text(result).frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                        Text("Original").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Text(editor.source?.text ?? "")
                    } else if showsChoices {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                            format("Paragraphs", .paragraphs, "text.alignleft")
                            format("Bullets", .bullets, "list.bullet")
                            format("Numbered", .numbered, "list.number")
                            format("Checklist", .checklist, "checklist")
                        }
                        format("Clean up", .cleanUp, "wand.and.stars")
                        if !styles.isEmpty { moreTools }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if editor.proposed != nil {
                if editor.source?.needsSelection == true {
                    selectionHint
                } else {
                    HStack {
                        backButton
                        replaceButton
                    }
                }
            }
        }
        .padding(.horizontal, 12)
    }

    private func format(_ title: LocalizedStringKey, _ kind: QuickTextEdit, _ symbol: String) -> some View {
        Button { run(kind) } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(KeyboardPalette.key(scheme), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
#endif
