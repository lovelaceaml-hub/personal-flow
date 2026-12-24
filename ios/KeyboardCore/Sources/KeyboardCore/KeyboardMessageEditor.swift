#if canImport(UIKit)
import Observation
import PersonalFlowContracts
import SwiftUI

@MainActor @Observable
final class KeyboardMessageEditor {
    enum Tool { case wand, format }

    /// After Clean up the bar offers the styles, whether it changed the text or found it clean.
    private enum Offer {
        case alreadyClean(MessageEdit)
        /// `seen` once the field has shown the new text. Until then it may still report the old one.
        case changed(seen: Bool)
    }

    private(set) var tool = Tool.wand
    private(set) var source: MessageEdit?
    private(set) var proposed: String?
    /// What Clean up made of a long text, so its preview is one tap away beside the styles.
    private(set) var cleaned: String?
    /// The style that is being written or shown.
    private(set) var style: ToneProfile?
    private(set) var busy = false
    private(set) var showingPanel = false
    private(set) var invalid = false
    private(set) var feedback = ""
    private(set) var undo: MessageEdit.Undo?
    private var offer: Offer? { didSet { if oldValue == nil, offer != nil { stylesAppeared() } } }
    @ObservationIgnored private var stylesShownAt: TimeInterval = 0
    @ObservationIgnored private var job: Task<Void, Never>?

    var offersStyles: Bool { offer != nil }

    /// False for a moment after the styles appear, so a double tap on the wand sends nothing.
    var takesStyleTaps: Bool { StyleRow.takesTaps(shownAt: stylesShownAt, now: ProcessInfo.processInfo.systemUptime) }

    private func stylesAppeared() { stylesShownAt = ProcessInfo.processInfo.systemUptime }

    /// The row goes, the text and its Undo stay.
    func leaveStyles() { offer = nil }

    func begin(_ input: MessageEdit?, with tool: Tool, present: Bool) {
        close()
        guard let input else {
            feedback = "Select the text to edit, up to 12,000 characters."
            return
        }
        // An Undo that belongs to other text must not stand beside this one.
        if input.original == input.text { undo = nil }
        self.tool = tool
        source = input
        showingPanel = present
    }

    /// Done with the tool. The text stays as it is, with Undo for what already changed.
    func close() {
        stop()
        source = nil
        invalid = false
        proposed = nil
        cleaned = nil
        style = nil
        showingPanel = false
        feedback = ""
        offer = nil
    }

    /// Stops what is being prepared and goes back to the choices.
    func cancel() {
        stop()
        style = nil
        proposed = cleaned
        if !showingPanel { source = nil }
    }

    func dismissFeedback() {
        feedback = ""
        if !showingPanel { source = nil }
    }

    func dismissUndo() {
        undo = nil
        offer = nil
        feedback = ""
    }

    private func stop() {
        job?.cancel()
        job = nil
        busy = false
    }

    func invalidate() {
        guard source != nil || offer != nil else { return }
        stop()
        proposed = nil
        cleaned = nil
        style = nil
        invalid = true
        source = nil
        offer = nil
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
        // Longer text cannot be replaced again without selecting it, and had its styles in the preview.
        if tool == .wand, replacement.utf16.count <= MessageEdit.previewLimit { offer = .changed(seen: false) }
    }

    func compareAgain() {
        proposed = nil
        feedback = ""
    }

    // MARK: Styles

    /// The text the offered styles are for, as long as it still stands there.
    func offered(document: KeyboardDocument, selected: String?, before: String?) -> MessageEdit? {
        switch offer {
        case .alreadyClean(let edit): edit.matches(document, selected: selected, before: before) ? edit : nil
        case .changed: undo.flatMap { .capture(after: $0, document: document, selected: selected, before: before) }
        case nil: nil
        }
    }

    /// The field reported a change. The styles leave with the text they were for.
    func follow(document: KeyboardDocument, selected: String?, before: String?) {
        guard source == nil, let offer else { return }
        let stands = offered(document: document, selected: selected, before: before) != nil
        switch offer {
        case .alreadyClean: if !stands { self.offer = nil }
        case .changed(let seen):
            if stands, !seen { self.offer = .changed(seen: true) }
            if !stands, seen { self.offer = nil }
        }
    }

    /// Takes up the offered text again, for one style or to show all of them.
    func resume(_ input: MessageEdit, present: Bool) {
        source = input
        invalid = false
        proposed = nil
        feedback = ""
        showingPanel = present
        if present { stylesAppeared() }
    }

    func showCleaned() {
        guard !busy, let cleaned else { return }
        style = nil
        feedback = ""
        proposed = cleaned
    }

    /// `offersStyles` is false when nothing may be sent.
    func run(_ action: QuickTextEdit, protected: Set<String>, level: CorrectionLevel, offersStyles: Bool,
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
                self.unchanged(by: action, input, offersStyles: offersStyles)
                return
            }
            self.proposed = result
            if input.requiresPreview(for: result) {
                if action == .cleanUp { self.cleaned = result }
                self.showingPanel = true
                self.stylesAppeared()
            } else {
                apply()
            }
        }
    }

    private func unchanged(by action: QuickTextEdit, _ input: MessageEdit, offersStyles: Bool) {
        if action != .cleanUp {
            feedback = "Select two or more items or sentences."
        } else if !offersStyles {
            feedback = "Already clean."
        } else if input.needsSelection {
            feedback = "Already clean. Select the whole message to rewrite it."
        } else {
            offer = input.original == input.text ? .alreadyClean(input) : .changed(seen: true)
        }
        if !showingPanel { source = nil }
    }

    func request(_ style: ToneProfile, using dictation: KeyboardDictation,
                 isCurrent: @escaping @MainActor () -> Bool) {
        guard let input = source, !invalid, !busy else { return }
        guard dictation.canRewrite, isCurrent() else { invalidate(); return }
        busy = true
        self.style = style
        proposed = nil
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
                    self.showingPanel = true
                    self.stylesAppeared()
                }
            } catch {
                guard !Task.isCancelled else { return }
                problem = "Writing service unavailable. Clean up and Format still work on this phone."
            }
            guard let self else { return }
            self.busy = false
            self.job = nil
            guard !problem.isEmpty else { return }
            self.feedback = problem
            self.style = nil
            self.proposed = self.cleaned
            if !self.showingPanel { self.source = nil }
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

/// The styles in one row, the one used last first. Nothing is sent before one is tapped.
struct StyleChips: View {
    let styles: [ToneProfile]
    var chosen: String?
    /// Shows what Clean up made, when that is one of the choices.
    var clean: (() -> Void)?
    let pick: (ToneProfile) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        ScrollViewReader { row in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let clean { chip("Clean up", isChosen: chosen == nil, action: clean) }
                    ForEach(styles) { style in
                        chip(style.name, isChosen: chosen == style.id) { pick(style) }
                            .accessibilityLabel(style.mayAddWords ? "\(style.name), may add words" : style.name)
                            .accessibilityHint("Sends this text to your writing service and shows the result first")
                            .id(style.id)
                    }
                }
                .padding(.trailing, 16)
            }
            // The last one fades, so it is clear that there are more.
            .mask(HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16)
            })
            .onChange(of: chosen, initial: true) { _, id in if let id { row.scrollTo(id, anchor: .center) } }
        }
        .frame(height: 44)
    }

    private func chip(_ name: String, isChosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name)
                .font(.system(size: 15, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 11)
                .frame(minWidth: 44)
                .frame(height: 34)
                .foregroundStyle(isChosen ? Color.white : .primary)
                .background(isChosen ? KeyboardPalette.teal : KeyboardPalette.key(scheme), in: RoundedRectangle(cornerRadius: 10))
                .opacity(isEnabled ? 1 : 0.5)
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The choices and the preview of the wand and of Format, in place of the keys.
struct MessageEditPanel: View {
    let editor: KeyboardMessageEditor
    /// Empty when nothing may be sent.
    let styles: [ToneProfile]
    /// The same styles in the order of the row they were chosen from.
    let row: [ToneProfile]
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

    private var isWand: Bool { editor.tool == .wand }
    private var needsSelection: Bool { editor.source?.needsSelection == true }
    private var showsChoices: Bool { editor.proposed == nil && !editor.busy && !editor.invalid }

    /// The wand keeps its styles in view, so another one is a single tap.
    @ViewBuilder
    private var header: some View {
        if isWand, !styles.isEmpty, !needsSelection, editor.proposed != nil || editor.busy {
            StyleChips(styles: row, chosen: editor.style?.id, clean: showCleaned, pick: rewrite)
                .disabled(editor.busy)
        } else {
            Text(editor.proposed != nil ? "Preview" : isWand ? "Rewrite" : "Format")
                .font(.headline).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }

    private var showCleaned: (() -> Void)? {
        guard editor.cleaned != nil else { return nil }
        return { editor.showCleaned() }
    }

    private var closeButton: some View {
        Button(editor.busy ? "Cancel" : "Close") { if editor.busy { editor.cancel() } else { editor.close() } }
            .frame(minWidth: 56, minHeight: 44)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// The original is on the left and the result on the right, or the choices are shared by both sides.
    private var openPanel: some View {
        FoldSides(.panel) {
            VStack(alignment: .leading, spacing: 8) {
                header
                status
                if editor.proposed != nil {
                    ScrollView { original }
                    if !needsSelection, !isWand { backButton }
                } else if showsChoices {
                    ScrollView {
                        VStack(spacing: 8) {
                            if isWand {
                                ForEach(styles.prefix((styles.count + 1) / 2)) { button($0) }
                            } else {
                                format("Paragraphs", .paragraphs, "text.alignleft")
                                format("Bullets", .bullets, "list.bullet")
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if isWand, showsChoices { sendsNote }
                    Spacer(minLength: 0)
                    closeButton
                }
                if let result = editor.proposed {
                    ScrollView { Text(result).frame(maxWidth: .infinity, alignment: .leading) }
                    writtenNote
                    if needsSelection { selectionHint } else { replaceButton }
                } else if showsChoices {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if isWand {
                                ForEach(styles.dropFirst((styles.count + 1) / 2)) { button($0) }
                            } else {
                                format("Numbered", .numbered, "list.number")
                                format("Checklist", .checklist, "checklist")
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var original: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Original").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(editor.source?.original ?? "")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var status: some View {
        if editor.busy {
            ProgressView(editor.style.map { "Your writing service is writing \($0.name)…" } ?? "Preparing edit…")
                .frame(maxWidth: .infinity)
        } else if !editor.feedback.isEmpty {
            Text(editor.feedback).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var sendsNote: some View {
        Text("A style sends this text to your writing service. You see the result first.")
            .font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var writtenNote: some View {
        if let style = editor.style {
            Text(style.mayAddWords ? "By your writing service. May add words." : "By your writing service.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var selectionHint: some View {
        Text("Select the full message to replace a long draft.").font(.footnote)
    }

    private var backButton: some View {
        Button("Back", action: editor.compareAgain).frame(minWidth: 60, minHeight: 44)
    }

    private var replaceButton: some View {
        Button(action: apply) {
            Text("Replace text")
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(.white)
                .background(KeyboardPalette.teal, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private var panel: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                header
                closeButton
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    status
                    if let result = editor.proposed {
                        Text(result).frame(maxWidth: .infinity, alignment: .leading)
                        writtenNote
                        Divider()
                        original
                    } else if showsChoices {
                        if isWand { sendsNote }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                            if isWand {
                                ForEach(styles) { button($0) }
                            } else {
                                format("Paragraphs", .paragraphs, "text.alignleft")
                                format("Bullets", .bullets, "list.bullet")
                                format("Numbered", .numbered, "list.number")
                                format("Checklist", .checklist, "checklist")
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if editor.proposed != nil {
                if needsSelection {
                    selectionHint
                } else {
                    HStack {
                        if !isWand { backButton }
                        replaceButton
                    }
                }
            }
        }
        .padding(.horizontal, 12)
    }

    private func button(_ style: ToneProfile) -> some View {
        choice({ rewrite(style) }) {
            VStack(spacing: 1) {
                Text(style.name).multilineTextAlignment(.center)
                if style.mayAddWords { Text("May add words").font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 6)
        }
    }

    private func format(_ title: LocalizedStringKey, _ kind: QuickTextEdit, _ symbol: String) -> some View {
        choice({ run(kind) }) { Label(title, systemImage: symbol) }
    }

    private func choice(_ action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) {
            label()
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(KeyboardPalette.key(scheme), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
#endif
