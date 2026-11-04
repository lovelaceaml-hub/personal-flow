import Foundation
import PersonalFlowContracts
import Testing
@testable import AppCore

/// The "Finish setup" card is the thing that replaces Phase 3's silent dead end, so what it
/// decides to say is worth pinning. Three of the four answers send Anthony to a different
/// place in Settings, and the fourth tells him he is done — getting one wrong sends him
/// hunting for a switch that is already on.
@Suite("What the Finish setup card decides to say")
struct KeyboardSetupStatusTests {

    private func container() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pf-setup-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeState(
        into container: URL, fullAccess: Bool, canReadCredentials: Bool
    ) {
        let now = Date()
        let envelope = Envelope(
            kind: .keyboardState,
            requestID: nil,
            createdAt: now,
            expiresAt: now.addingTimeInterval(3600),
            owner: Owner(keyboardInstanceID: UUID(), generation: 0),
            payload: KeyboardStatePayload(
                hasFullAccess: fullAccess, appGroupUsable: true,
                canReadCredentials: canReadCredentials, seenAt: now,
                memoryUsedMB: 12.5, memoryAvailableMB: 160
            )
        )
        try? AppGroupIO.write(envelope, to: AppGroup.keyboardStateURL(container: container))
    }

    /// No `keyboard-state.json` at all. The keyboard cannot write to the shared container
    /// without Full Access, so silence means either "never added" or "added, no Full
    /// Access" — and `AppleKeyboards` is the only thing that tells those apart.
    private func emptyDefaults(_ name: String, installed: Bool) -> UserDefaults {
        let suiteName = "\(AppGroup.identifier).setup-\(name)"
        let suite = UserDefaults(suiteName: "\(AppGroup.identifier).setup-\(name)")!
        suite.removePersistentDomain(forName: suiteName)
        if installed { suite.set([PFIdentity.synthetic(suffix: "setup").keyboardBundleID], forKey: "AppleKeyboards") }
        return suite
    }

    @Test("no state file and the keyboard is not in the system list — add it")
    func neverAdded() {
        let status = KeyboardSetupStatus.current(
            isPaired: true, defaults: emptyDefaults("a", installed: false), container: container(),
            identity: PFIdentity.synthetic(suffix: "setup")
        )
        #expect(status.step == .addTheKeyboard)
        #expect(status.isReady == false)
    }

    @Test("no state file but it IS in the system list — Full Access is the missing step")
    func addedWithoutFullAccess() {
        let status = KeyboardSetupStatus.current(
            isPaired: true, defaults: emptyDefaults("b", installed: true), container: container(),
            identity: PFIdentity.synthetic(suffix: "setup")
        )
        #expect(status.step == .allowFullAccess)
    }

    @Test("the keyboard says Full Access is off, whatever the system list says")
    func keyboardReportsNoFullAccess() {
        let dir = container()
        writeState(into: dir, fullAccess: false, canReadCredentials: false)
        let status = KeyboardSetupStatus.current(
            isPaired: true, defaults: emptyDefaults("c", installed: true), container: dir,
            identity: PFIdentity.synthetic(suffix: "setup")
        )
        #expect(status.step == .allowFullAccess)
        #expect(status.memorySummary == "12.5 MB used, 160.0 MB available")
    }

    /// The finding this whole type exists for. Without it, a shared Keychain group that did
    /// not survive signing looks exactly like "you never paired this phone" — and re-pairing
    /// would not fix it, so he would do it twice and conclude the app is broken.
    @Test("paired, Full Access on, but the keyboard cannot read the token — say THAT")
    func cannotSeeThePairing() {
        let dir = container()
        writeState(into: dir, fullAccess: true, canReadCredentials: false)
        let status = KeyboardSetupStatus.current(
            isPaired: true, defaults: emptyDefaults("d", installed: true), container: dir,
            identity: PFIdentity.synthetic(suffix: "setup")
        )
        #expect(status.step == .keyboardCannotSeeThePairing)
        #expect(status.title.contains("can't see your pairing"))
    }

    @Test("not paired yet — 'the keyboard cannot see the pairing' would be true and useless")
    func notPairedIsNotAKeychainProblem() {
        let dir = container()
        writeState(into: dir, fullAccess: true, canReadCredentials: false)
        let status = KeyboardSetupStatus.current(
            isPaired: false, defaults: emptyDefaults("e", installed: true), container: dir,
            identity: PFIdentity.synthetic(suffix: "setup")
        )
        #expect(status.step == .ready)
    }

    @Test("everything in place")
    func ready() {
        let dir = container()
        writeState(into: dir, fullAccess: true, canReadCredentials: true)
        let status = KeyboardSetupStatus.current(
            isPaired: true, defaults: emptyDefaults("f", installed: true), container: dir,
            identity: PFIdentity.synthetic(suffix: "setup")
        )
        #expect(status.isReady)
        #expect(status.lastSeen != nil)
    }

    @Test("an unreachable shared container is not read as 'ready'")
    func noContainer() {
        let status = KeyboardSetupStatus.current(
            isPaired: true, defaults: emptyDefaults("g", installed: true), container: nil,
            identity: PFIdentity.synthetic(suffix: "setup")
        )
        #expect(status.isReady == false)
    }
}
