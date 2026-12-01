#if os(iOS) && canImport(WebKit)
import Foundation
import Testing
import UIKit
import WebKit
@testable import KeyboardCore

/// Round 2 (P2): a cancel that arrives while a start is still waiting for the hidden page must end the
/// start. Before the fix the start went on, created the WAV and opened the mic after the user cancelled.
/// Timing-sensitive: it assumes the page has not finished loading within 1 ms of the start. Run on the simulator only.
@Suite("WebMicRecorder cancel during page load", .serialized)
@MainActor
struct WebMicCancelDuringLoadTests {

    @Test("cancel while start is parked on page load ends the start and leaves no WAV")
    func cancelDuringPageLoadEndsStart() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()

        let recorder = WebMicRecorder()
        recorder.syntheticToneHz = 440
        recorder.attach(to: window.rootViewController!.view)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("webmic-cancel-load-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }

        let pendingStart = Task { try await recorder.start(to: url) { _ in } }
        try await Task.sleep(for: .milliseconds(1))
        recorder.cancel()

        do {
            try await pendingStart.value
            Issue.record("start should have been cancelled while parked on the page")
        } catch {
            #expect(error is CancellationError)
        }
        #expect(recorder.isRecording == false)
        #expect(FileManager.default.fileExists(atPath: url.path) == false, "cancelled start left a WAV behind")
        recorder.detach()
    }
}
#endif
