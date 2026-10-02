import Foundation
import PersonalFlowContracts
import Testing
@testable import AppCore

/// The shared dictation core moved to `KeyboardCore` in Phase 3B and is re-exported from
/// `SharedCore.swift`. Everything else in this package is `#if os(iOS)`, so this suite is
/// what a Mac-side `swift test` of AppCore can actually prove: that `import AppCore` alone
/// still hands you the core. Without the re-export this file stops compiling, which is the
/// point — a silent removal would break `SessionHost`, the app's views and
/// `VerifyPhonePath` all at once, and the failure would surface as a wall of unrelated
/// "cannot find type" errors somewhere else.
@Suite("AppCore re-exports the shared dictation core")
struct KeyboardCoreExportTests {

    @Test("The endpoint type is reachable through AppCore")
    func endpointIsReachable() throws {
        let endpoint = try #require(DaemonEndpoint(text: "anthonys-macbook-pro.tailb0b3c2.ts.net:8444"))
        #expect(endpoint.dictateURL.path == "/api/dictate")
    }

    @Test("Credentials, the client, the spool and the audio format are all reachable")
    func coreTypesAreReachable() {
        let credentials = DeviceCredentials(
            store: InMemorySecretStore(),
            defaults: UserDefaults(suiteName: "\(AppGroup.identifier).export")!,
            identity: PFIdentity.synthetic(suffix: "export")
        )
        #expect(credentials.isPaired == false)
        _ = DictateClient(credentials: credentials)
        _ = DictationSpool(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("pf-export-check-\(UUID().uuidString)", isDirectory: true))
        #expect(DictationAudioFormat.sampleRate == 16_000)
    }
}
