import AppKit
import PersonalFlowContracts
import PersonalFlowCore
import SwiftUI

/// What the panel beside selected text shows: the choices, the wait, then the result, all in one place.
@MainActor @Observable
final class TransformPanelModel {
    enum Step: Equatable {
        case choices
        case writing(String)
        case result(original: String, text: String, note: String, canReplace: Bool = true)
    }

    var step = Step.choices
    var styles: [ToneProfile] = []
    /// What Return picks: at first the style used last, then wherever the arrow keys go. Clean up is 0.
    var highlighted: Int?
    var note = ""

    var onCleanUp: (() -> Void)?
    var onChoose: ((ToneProfile) -> Void)?
    var onApply: (() -> Void)?
    var onBack: (() -> Void)?
    var onCancel: (() -> Void)?

    func choose(_ index: Int) {
        if index == 0 { onCleanUp?() } else if styles.indices.contains(index - 1) { onChoose?(styles[index - 1]) }
    }

    /// Whether the key means something at this step.
    func accepts(_ key: RewritePanelRules.Key) -> Bool {
        switch (key, step) {
        case (.dismiss, _), (.up, .choices), (.down, .choices), (.confirm, .result): true
        case (.choose(let index), .choices): index <= styles.count
        case (.confirm, .choices): highlighted != nil
        default: false
        }
    }

    func handle(_ key: RewritePanelRules.Key) {
        guard accepts(key) else { return }
        switch key {
        case .dismiss: onCancel?()
        case .choose(let index): choose(index)
        case .up: highlighted = max(0, (highlighted ?? 1) - 1)
        case .down: highlighted = min(styles.count, (highlighted ?? -1) + 1)
        case .confirm: if step == .choices { highlighted.map(choose) } else { onApply?() }
        }
    }
}

struct TransformPanelView: View {
    let model: TransformPanelModel

    var body: some View {
        Group {
            switch model.step {
            case .choices: choices.frame(width: 280)
            case .writing(let name): writing(name).frame(width: 280)
            case .result(let original, let text, let note, let canReplace): result(original, text, note, canReplace).frame(width: 400)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.12)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .flowTint()
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(0, "Clean up", symbol: "wand.and.stars")
            if !model.note.isEmpty {
                Text(model.note).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 4)
            }
            if !model.styles.isEmpty {
                Divider().padding(.vertical, 4)
                Text("A style sends this text to your writing service. You see the result first.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.bottom, 4)
                ScrollViewReader { list in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(model.styles.enumerated()), id: \.element.id) { index, style in
                                row(index + 1, style.name, aside: style.mayAddWords ? "May add words" : nil).id(index + 1)
                            }
                        }
                    }
                    // Eight and a half rows, so it shows that there are more.
                    .frame(height: min(CGFloat(model.styles.count), 8.5) * 28)
                    .onChange(of: model.highlighted, initial: true) { _, index in if let index { list.scrollTo(index) } }
                }
            }
        }
        .padding(6)
    }

    private func row(_ index: Int, _ name: String, symbol: String? = nil, aside: String? = nil) -> some View {
        Button { model.choose(index) } label: {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).foregroundStyle(FlowTheme.accent) }
                Text(name).lineLimit(1)
                Spacer(minLength: 8)
                if let aside { Text(aside).font(.footnote).foregroundStyle(.secondary) }
                if model.highlighted == index { Image(systemName: "return").font(.footnote).foregroundStyle(FlowTheme.accent) }
                Text(index < 9 ? "\(index + 1)" : "").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 12, alignment: .trailing)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelRowStyle(isHighlighted: model.highlighted == index))
        .accessibilityAddTraits(model.highlighted == index ? .isSelected : [])
        .accessibilityHint(index == 0 ? "On this Mac" : "Sends this text to your writing service and shows the result first")
    }

    private func writing(_ name: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Your writing service is writing \(name)…").lineLimit(2)
            Spacer(minLength: 4)
            Button("Cancel") { model.onCancel?() }
        }
        .padding(12)
    }

    private func result(_ original: String, _ text: String, _ note: String, _ canReplace: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            passage(text, most: 220)
            Text(note).font(.footnote).foregroundStyle(.secondary)
            Divider()
            Text("Original").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
            passage(original, most: 90).foregroundStyle(.secondary)
            HStack {
                Button("Keep original") { model.onCancel?() }.help("Esc")
                if !model.styles.isEmpty { Button("Other styles") { model.onBack?() } }
                Spacer()
                Button { model.onApply?() } label: {
                    Label(canReplace ? "Replace text" : "Copy", systemImage: canReplace ? "return" : "doc.on.doc")
                }
                .buttonStyle(PanelMainStyle()).help("Return")
            }
        }
        .padding(12)
    }

    private func passage(_ text: String, most: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            Text(text).fixedSize(horizontal: false, vertical: true)
            ScrollView { Text(text).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .frame(maxWidth: .infinity, maxHeight: most, alignment: .topLeading)
    }
}

/// Filled whether or not the panel has the keys. The system's own prominent button turns grey without them.
private struct PanelMainStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(FlowTheme.onAccent)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(FlowTheme.accent, in: RoundedRectangle(cornerRadius: 6))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}

private struct PanelRowStyle: ButtonStyle {
    let isHighlighted: Bool
    @State private var isOver = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(isHighlighted || isOver || configuration.isPressed ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 6))
            .onHover { isOver = $0 }
    }
}

/// Nonactivating, so the other app stays in front and keeps its selection.
private final class KeyPanel: NSPanel {
    var takesKeys = false
    enum Press { case done, onRelease, ignored }
    /// What hands the keys back acts when its key comes up. One still held would type over the selected text.
    var onPress: ((NSEvent) -> Press)?
    var onRelease: ((NSEvent) -> Void)?
    private var pressed: UInt16?
    override var canBecomeKey: Bool { takesKeys }
    override func keyDown(with event: NSEvent) {
        if event.isARepeat, pressed == event.keyCode { return }
        switch onPress?(event) ?? .ignored {
        case .done: break
        case .onRelease: pressed = event.keyCode
        case .ignored: super.keyDown(with: event)
        }
    }
    override func keyUp(with event: NSEvent) {
        guard pressed == event.keyCode else { return }
        pressed = nil
        onRelease?(event)
    }
    /// ⌘Q here would quit this app instead of the one in front, and ⌘V would go nowhere.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        onCommand?()
        return true
    }
    var onCommand: (() -> Void)?
    override func cancelOperation(_ sender: Any?) {}
}

@MainActor
final class TransformReviewPanel: NSObject, NSWindowDelegate {
    let model = TransformPanelModel()
    private var panel: KeyPanel?
    private var anchor = CGRect.zero

    func choose(_ styles: [ToneProfile], last: String?, near text: CGRect?) {
        if let text { anchor = text }
        model.styles = styles
        model.highlighted = styles.firstIndex { $0.id == last }.map { $0 + 1 }
        model.note = ""
        show(.choices, takesKeys: true)
    }

    /// Says why nothing changed, with the choices still there.
    func say(_ note: String, takesKeys: Bool = true) {
        model.note = note
        show(.choices, takesKeys: takesKeys)
    }

    /// Gives the keys back to the other app at once, so its selection can be checked again.
    func wait(for name: String) { show(.writing(name), takesKeys: false) }

    func review(original: String, result: String, note: String, canReplace: Bool, takesKeys: Bool = true, offersOthers: Bool = true) {
        if !offersOthers { model.styles = [] }
        show(.result(original: original, text: result, note: note, canReplace: canReplace), takesKeys: takesKeys)
    }

    private func show(_ step: TransformPanelModel.Step, takesKeys: Bool) {
        let window = panel ?? make()
        panel = window
        // Only a window that leaves gives up the keys.
        if window.isKeyWindow, !takesKeys {
            window.takesKeys = false
            window.orderOut(nil)
        }
        model.step = step
        window.takesKeys = takesKeys
        window.layoutIfNeeded()
        let size = window.contentView?.fittingSize ?? window.frame.size
        let middle = CGPoint(x: anchor.midX, y: anchor.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(middle) } ?? NSScreen.main
        let origin = RewritePanelRules.origin(size: size, near: anchor, in: screen?.visibleFrame ?? .zero)
        window.setFrame(NSRect(origin: origin, size: size), display: true)
        if takesKeys { window.makeKeyAndOrderFront(nil) } else { window.orderFrontRegardless() }
        window.invalidateShadow()
    }

    private func make() -> KeyPanel {
        let window = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 200),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Clean up or rewrite"
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.delegate = self
        let hosting = NSHostingView(rootView: TransformPanelView(model: model))
        hosting.sizingOptions = [.minSize, .intrinsicContentSize]
        window.contentView = hosting
        func meaning(_ event: NSEvent) -> RewritePanelRules.Key? {
            RewritePanelRules.key(for: event.keyCode, commandOrControl: !event.modifierFlags.isDisjoint(with: [.command, .control]))
        }
        window.onPress = { [weak self] event in
            guard let self else { return .ignored }
            if let key = meaning(event), self.model.accepts(key) {
                guard key == .up || key == .down else { return .onRelease }
                self.model.handle(key)
                return .done
            }
            // Typing goes on in the other app, so the list must not stand in the way.
            guard self.model.step == .choices else { return .ignored }
            self.model.onCancel?()
            return .done
        }
        window.onRelease = { [weak self] event in
            if let key = meaning(event) { self?.model.handle(key) }
        }
        window.onCommand = { [weak self] in
            if self?.model.step == .choices { self?.model.onCancel?() }
        }
        return window
    }

    /// A click elsewhere puts the list away. A finished result waits.
    func windowDidResignKey(_ notification: Notification) {
        guard let panel, panel.isVisible, panel.takesKeys, model.step == .choices else { return }
        model.onCancel?()
    }

    func close() {
        let window = panel
        panel = nil
        window?.orderOut(nil)
    }
}
