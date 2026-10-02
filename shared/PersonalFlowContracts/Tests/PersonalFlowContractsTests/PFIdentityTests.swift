import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Quality-parity build identity")
struct PFIdentityTests {
    private func info() -> [String: Any] {
        [
            "CFBundleDisplayName": "Personal Flow Quality Parity",
            "PFIdentityProfile": "qualityparity",
            "PFAppGroup": "group.com.anthony.personalflow.qualityparity",
            "PFKeychainService": "com.anthony.personalflow.qualityparity.device",
            "PFKeychainAccessGroup": "U68DJQ225F.com.anthony.personalflow.qualityparity.shared",
            "PFDarwinPrefix": "com.anthony.personalflow.qualityparity",
            "PFKeyboardBundleID": "com.anthony.personalflow.qualityparity.keyboard",
            "PFAppBundleID": "com.anthony.personalflow.qualityparity",
            "PFSourceCommit": "abc123",
            "PFSourceDirty": "0"
        ]
    }

    @Test("missing identity keys fail closed")
    func missingKeyFails() {
        var values = info()
        values.removeValue(forKey: "PFAppGroup")
        #expect(PFIdentity(infoDictionary: values) == nil)
    }

    @Test("a non-quality-parity profile fails closed")
    func wrongProfileFails() {
        var values = info()
        values["PFIdentityProfile"] = "production"
        #expect(PFIdentity(infoDictionary: values) == nil)
    }

    @Test("a production-looking identifier fails closed")
    func productionIdentifierFails() {
        var values = info()
        let production = ["com", "anthony", "personalflow"].joined(separator: ".")
        values["PFAppBundleID"] = production
        #expect(PFIdentity(infoDictionary: values) == nil)
    }

    @Test("synthetic identities are complete and isolated")
    func syntheticIsComplete() {
        let identity = PFIdentity.synthetic(suffix: "identity")
        let values = [
            identity.profile, identity.displayName, identity.appBundleID,
            identity.keyboardBundleID, identity.appGroup, identity.keychainService,
            identity.keychainAccessGroup, identity.darwinPrefix,
            identity.sourceCommit, identity.sourceDirty
        ]
        #expect(values.allSatisfy { !$0.isEmpty && $0.hasPrefix("test.qualityparity.") })
        #expect(identity.appBundleID != "com.anthony.personalflow.qualityparity")
    }

    @Test("Darwin names compose the injected prefix and suffix")
    func darwinNameComposes() {
        let identity = PFIdentity.synthetic(suffix: "darwin")
        #expect(identity.darwinName(.recordStart) == "\(identity.darwinPrefix).rec.start")
        #expect(identity.darwinName(.recordStop) == "\(identity.darwinPrefix).rec.stop")
    }

    @Test("swift test has no bundle identity and App Group falls back to its sentinel")
    func appGroupFailsClosedWithoutBundleIdentity() {
        #expect(PFIdentity.current == nil)
        #expect(AppGroup.identifier == PFIdentity.unconfiguredAppGroup)
    }

    @Test("the sentinel App Group probe never touches the filesystem")
    func sentinelAppGroupProbeShortCircuits() {
        let probe = AppGroup.probe(identifier: PFIdentity.unconfiguredAppGroup)
        #expect(probe.availability == .containerMissing)
        #expect(probe.containerPath == nil)
        #expect(probe.detail?.contains("never probed") == true)
    }
}
