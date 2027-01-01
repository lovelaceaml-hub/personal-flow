import SwiftUI
import UIKit
@testable import KeyboardCore
import PersonalFlowContracts

// Simulator-only host. No app account, shared container, network or live keyboard data.
@main
struct Comparison: App {
    var body: some Scene {
        WindowGroup { Host().ignoresSafeArea() }
    }
}

struct Host: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ComparisonController { ComparisonController() }
    func updateUIViewController(_ uiViewController: ComparisonController, context: Context) {}
}

@MainActor
final class ComparisonController: UIViewController {
    private let target = KeyboardSelfTest.Field()
    private let personalFlow = ProcessInfo.processInfo.arguments.contains("-personalFlow")
    private var input: KeyboardDictation?
    private var keyboard: UIViewController?
    private let status = UILabel()
    private let reset = UIButton(type: .system)
    private var resets = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        reset.frame = CGRect(x: 16, y: 84, width: 120, height: 54)
        reset.accessibilityIdentifier = "resetField"
        reset.setTitle("Clear", for: .normal)
        reset.addTarget(self, action: #selector(clear), for: .touchUpInside)
        view.addSubview(reset)
        status.frame = CGRect(x: 150, y: 84, width: 230, height: 54)
        status.text = personalFlow ? "Personal Flow" : "Apple"
        status.accessibilityIdentifier = "keyboardMap"
        view.addSubview(status)
        target.field.accessibilityIdentifier = "sample"
        target.field.font = .systemFont(ofSize: 23)
        target.field.autocapitalizationType = .none
        target.field.autocorrectionType = .yes
        target.field.spellCheckingType = .yes
        target.field.keyboardType = .default
        target.autocapitalization = .none
        view.addSubview(target.field)
    }

    @objc private func clear() {
        target.field.text = ""
        target.documentID = UUID()
        target.documentRevision += 1
        input?.hostFieldDidChange()
        resets += 1
        reset.setTitle("Clear \(resets)", for: .normal)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = view.bounds.width
        target.field.frame = CGRect(x: 14, y: 155, width: width - 28, height: 170)
        if let keyboard {
            let height = KeyboardRootView.preferredHeight(for: width)
            keyboard.view.frame = CGRect(x: 0, y: view.bounds.height - height - 45, width: width, height: height)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard personalFlow else {
            target.field.becomeFirstResponder()
            return
        }
        guard keyboard == nil else { return }
        // The identical mounted SwiftUI keyboard and host callbacks used by KeyboardSelfTest.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            let db = try FlowDatabase(rootDirectory: root)
            let config = CloudConfig(openAIKey: "fixture", realtimeStreamingEnabled: false)
            let coordinator = DictationCoordinator(database: db, vault: KeychainVault(readOnly: config),
                                                   transport: KeyboardSelfTest.OfflineTranscript())
            let model = KeyboardDictation(testing: coordinator, target: target)
            input = model
            target.onHostChange = { [weak model] in model?.hostFieldDidChange() }
            let host = UIHostingController(rootView: KeyboardRootView(dictation: model, target: target))
            keyboard = host
            addChild(host)
            view.addSubview(host.view)
            host.didMove(toParent: self)
            view.setNeedsLayout()
            Task { @MainActor in
                for _ in 0..<50 {
                    try? await Task.sleep(for: .milliseconds(150))
                    if self.publishKeys(host.view) { break }
                }
            }
        } catch { status.text = "Host failed" }
    }

    // Read rendered key locations only. Every key, including Space, receives a UI test touch.
    private func publishKeys(_ node: UIView) -> Bool {
        if let touch = node as? SwipeTouchSurface.TouchView, let grid = touch.surface?.grid,
           grid.letters.count == 26, let space = grid.rows.last?.first(where: { $0.key == .space }) {
            var keys = grid.letters
            keys["space"] = space.face
            let positions: [String: [Double]] = keys.mapValues {
                let point = touch.convert(CGPoint(x: $0.midX, y: $0.midY), to: nil)
                return [Double(point.x), Double(point.y)]
            }
            guard let data = try? JSONEncoder().encode(positions) else { return false }
            status.accessibilityValue = String(decoding: data, as: UTF8.self)
            return true
        }
        for subview in node.subviews where publishKeys(subview) { return true }
        return false
    }
}
