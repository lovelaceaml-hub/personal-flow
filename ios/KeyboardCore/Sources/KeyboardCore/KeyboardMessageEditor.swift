#if canImport(UIKit)
import Observation
import PersonalFlowContracts
import SwiftUI

@MainActor @Observable
final class KeyboardMessageEditor {
    private(set) var source: MessageEdit?
    /// The new text, when it is shown before it replaces anything.
    private(set) var proposed: String?
    /// The style that wrote `proposed`. Nil when it was made on this phone.
    private(set) var style: ToneProfile?
    /// The style the writing service is working on.
    private(set) var writing: ToneProfile?
    private(set) var busy = false
    private(set) var showingPanel = false
    private(set) var invalid = false
    private(set) var feedback = ""
    private(set) var undo: MessageEdit.Undo?
    @ObservationIgnored private var job: Task<Void, Never>?

    func begin(_ input: MessageEdit?) {
        close()
        guard let input else {
            feedback = "Select the text to edit, up to 12,000 characters."
            return
        }
        source = input
    }

    /// Done with the tool. The text stays as it is, with Undo for what already changed.
    func close() {
        stop()
        source = nil
        invalid = false
        proposed = nil
        style = nil
        showingPanel = false
        feedback = ""
    }

    /// Stops what is being prepared. A result that was already on screen stays there.
    func cancel() {
        stop()
        if !showingPanel { source = nil }
    }

    func dismissFeedback() {
        feedback = ""
        if !showingPanel { source = nil }
    }

    func dismissUndo() {
        undo = nil
        feedback = ""
    }

    private func stop() {
        job?.cancel()
        job = nil
        busy = false
        writing = nil
    }

    func invalidate() {
        guard source != nil else { return }
        stop()
        proposed = nil
        style = nil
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

    /// Clean up and Format, on this phone. Short text changes at once, longer text is shown first.
    /// `mayEnd` is false in a field for a few words, such as a search or a title.
    func run(_ action: QuickTextEdit, protected: Set<String>, level: CorrectionLevel, mayEnd: Bool,
             isCurrent: @escaping @MainActor () -> Bool,
             apply: @escaping @MainActor () -> Void) {
        guard !busy, !invalid, let input = source else { return }
        busy = true
        feedback = ""
        let text = input.text, endsText = mayEnd && input.endsText
        job = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                action.apply(to: text, protected: protected, level: level, endsText: endsText)
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            self.stop()
            guard isCurrent() else { self.invalidate(); return }
            guard !result.isEmpty, result != text else {
                self.report(action == .cleanUp ? "Already clean." : "Select two or more items or sentences.")
                return
            }
            self.proposed = result
            self.style = nil
            if input.requiresPreview(for: result) {
                self.showingPanel = true
            } else {
                apply()
            }
        }
    }

    /// Sends the text to the writing service. The result is always shown first.
    func request(_ style: ToneProfile, using dictation: KeyboardDictation,
                 isCurrent: @escaping @MainActor () -> Bool) {
        guard let input = source, !invalid, !busy else { return }
        guard dictation.canRewrite, isCurrent() else { invalidate(); return }
        // iOS may show the keyboard only the end of a long text, and it could not be replaced.
        guard !input.needsSelection else { report("Select the whole message to rewrite it."); return }
        busy = true
        writing = style
        feedback = ""
        job = Task { [weak self] in
            var problem = ""
            do {
                let output = try await dictation.rewrite(LocalCleanup.forRewriting(input.original), style: style)
                guard !Task.isCancelled, let self else { return }
                guard isCurrent() else { self.invalidate(); return }
                if !output.verdict.ok {
                    problem = output.verdict.message ?? "The rewrite could not be checked, so your text was left alone."
                } else if output.rewrittenText.isEmpty || output.rewrittenText == input.text {
                    problem = "No changes suggested. Try another style."
                } else {
                    self.proposed = output.rewrittenText
                    self.style = style
                    self.showingPanel = true
                }
            } catch {
                guard !Task.isCancelled else { return }
                problem = "Writing service unavailable. Clean up and formatting still work on this phone."
            }
            guard let self else { return }
            self.stop()
            if !problem.isEmpty { self.report(problem) }
        }
    }

    /// In the bar, or above a result that is still on screen.
    private func report(_ message: String) {
        feedback = message
        if !showingPanel { source = nil }
    }
}

/// The result of Clean up, a style or a format before it replaces anything, in place of the keys.
struct MessageEditPanel<Wand: View>: View {
    let editor: KeyboardMessageEditor
    let apply: () -> Void
    @ViewBuilder let wand: Wand
    @Environment(\.colorScheme) private var scheme
    @Environment(\.keyboardArrangement) private var arrangement

    var body: some View {
        Group {
            if arrangement == .standard { panel } else { openPanel }
        }
        .padding(.bottom, 6)
        .tint(KeyboardPalette.accent(scheme))
    }

    private var needsSelection: Bool { editor.source?.needsSelection == true }

    private var closeButton: some View {
        KeyboardRoundButton(editor.busy ? "Cancel" : "Close", icon: "xmark") {
            if editor.busy { editor.cancel() } else { editor.close() }
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(editor.style?.name ?? "Preview").font(.headline).accessibilityAddTraits(.isHeader)
            if let style = editor.style {
                Text(style.mayAddWords ? "By your writing service. May add words." : "By your writing service.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// The original is on the left and the result on the right.
    private var openPanel: some View {
        FoldSides(.panel) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    closeButton
                    title
                    Spacer(minLength: 0)
                }
                ScrollView { original }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Spacer(minLength: 0)
                    wand.disabled(editor.busy || editor.source == nil)
                }
                ScrollView { result }
                footer
            }
        }
    }

    private var panel: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                closeButton
                title
                Spacer(minLength: 0)
                wand.disabled(editor.busy || editor.source == nil)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    result
                    if !editor.busy, editor.proposed != nil {
                        Divider()
                        original
                    }
                }
            }
            footer
        }
        .padding(.horizontal, 12)
    }

    private var original: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Original").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(editor.source?.original ?? "")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var result: some View {
        if editor.busy {
            ProgressView(editor.writing.map { "Your writing service is writing \($0.name)…" } ?? "Preparing edit…")
                .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if !editor.feedback.isEmpty {
                    Text(editor.feedback).font(.subheadline).foregroundStyle(.secondary)
                }
                if let text = editor.proposed { Text(text) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if editor.proposed != nil, !editor.busy {
            if needsSelection {
                Text("Select the full message to replace a long draft.").font(.footnote)
            } else {
                Button(action: apply) {
                    Text("Replace text")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(.white)
                        .background(KeyboardPalette.teal, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A round control over the panels that take the place of the keys.
struct KeyboardRoundButton: View {
    private let title: LocalizedStringKey
    private let icon: String
    private let isMain: Bool
    private let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: LocalizedStringKey, icon: String, isMain: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.isMain = isMain
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            KeyboardRoundIcon(icon: icon, isMain: isMain).opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }
}

struct KeyboardRoundIcon: View {
    let icon: String
    var isMain = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(isMain ? Color.white : .primary)
            .frame(width: 44, height: 44)
            .background(isMain ? KeyboardPalette.teal : KeyboardPalette.key(scheme), in: Circle())
            .contentShape(Circle())
    }
}
#endif
