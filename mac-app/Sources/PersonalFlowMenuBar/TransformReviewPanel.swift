import AppKit
import SwiftUI
import PersonalFlowContracts

/// Nonactivating so the target application's selection remains available for verification.
@MainActor
final class TransformReviewPanel {
    private var panel: NSPanel?
    var onChoose: ((ToneProfile) -> Void)?
    var onApply: (() -> Void)?
    var onCancel: (() -> Void)?

    func choose(_ styles: [ToneProfile], original: String) {
        show(AnyView(VStack(alignment: .leading, spacing: 12) {
            Text("Rewrite selection").font(.title2.bold())
            comparison("Selected text", text: original)
            Text("Choose a style. This sends the selected text to your writing service.")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(styles) { [weak self] style in
                        HStack(spacing: 8) {
                            Button(style.name) { [weak self] in self?.onChoose?(style) }
                                .help(style.summary ?? "")
                            if style.mayAddWords { Text("May add words").font(.footnote).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 240)
            Button("Cancel") { [weak self] in self?.onCancel?() }
                .keyboardShortcut(.cancelAction)
        }.padding(20).frame(width: 380)))
    }

    func review(original: String, result: String) {
        show(AnyView(VStack(alignment: .leading, spacing: 12) {
            Text("Review rewrite").font(.title2.bold())
            comparison("Original", text: original)
            comparison("Result", text: result)
            HStack {
                Button("Keep original") { [weak self] in self?.onCancel?() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Apply result") { [weak self] in self?.onApply?() }
                    .disabled(original == result)
            }
        }.padding(20).frame(width: 440)))
    }

    private func comparison(_ label: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.headline)
            ScrollView {
                Text(text).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 110)
        }
    }

    private func show(_ content: AnyView) {
        close()
        let window = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .titled],
                             backing: .buffered, defer: false)
        window.title = "Personal Flow"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.contentView = NSHostingView(rootView: content)
        window.center()
        panel = window
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }
}
