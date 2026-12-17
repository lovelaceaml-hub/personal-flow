import AppKit
import SwiftUI
import PersonalFlowContracts

/// Nonactivating so the target application's selection remains available for verification.
@MainActor
final class TransformReviewPanel {
    private var panel: NSPanel?
    var onChoose: ((TransformSpec) -> Void)?
    var onApply: (() -> Void)?
    var onCancel: (() -> Void)?

    func choose(_ transforms: [TransformSpec], original: String) {
        show(AnyView(VStack(alignment: .leading, spacing: 12) {
            Text("Transform selection").font(.title2.bold())
            comparison("Selected text", text: original)
            Text("Choose a transform to send this selection to your configured provider.")
                .font(.callout).foregroundStyle(.secondary)
            if transforms.isEmpty { Text("Add a transform in Personal Flow first.") }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(transforms) { [weak self] spec in
                        Button(spec.name) { [weak self] in self?.onChoose?(spec) }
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
            Text("Review transform").font(.title2.bold())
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
