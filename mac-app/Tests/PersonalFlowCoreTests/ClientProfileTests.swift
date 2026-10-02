import Foundation
import Testing
@testable import PersonalFlowCore

@Suite("Client profiles")
struct ClientProfileTests {

    private let qualityStateRoot = "/tmp/personal-flow/.quality-parity-state/mac-client"

    private func qualityInfo(
        stateRoot: String? = nil,
        bundleID: String = "com.anthony.personal-flow-menubar.quality-parity"
    ) -> [String: Any] {
        [
            "CFBundleIdentifier": bundleID,
            "PFClientProfile": "quality-parity",
            "PFStateRoot": stateRoot ?? qualityStateRoot,
            "PFSourceCommit": "abc123",
            "PFSourceDirty": "0"
        ]
    }

    @Test("quality-parity loads with its exact isolated constants")
    func qualityParityConstants() throws {
        let profile = try #require(
            ClientProfile.load(
                infoDictionary: qualityInfo(),
                environment: ["PF_DATA_DIR": "/tmp/should-be-ignored"]
            )
        )
        #expect(profile.name == "quality-parity")
        #expect(profile.bundleID == "com.anthony.personal-flow-menubar.quality-parity")
        #expect(profile.displayName == "Personal Flow Quality Parity")
        #expect(profile.processName == "Personal Flow Quality Parity")
        #expect(profile.baseURL.absoluteString == "http://127.0.0.1:8827")
        #expect(profile.stateRoot.path == qualityStateRoot)
        #expect(profile.logSubsystem == "com.anthony.personal-flow-menubar.quality-parity")
        #expect(profile.triggersEnabledByDefault == false)
        #expect(profile.loginItemAllowed == false)
        #expect(profile.menuBarPrefix == "QP ")
        #expect(profile.sourceCommit == "abc123")
        #expect(profile.sourceDirty == "0")
        #expect(profile.isQualityParity)
    }

    @Test("invalid profile maps to the fail-closed startup decision")
    func startupDecisionRefusesMissingProfile() throws {
        let profile = try #require(
            ClientProfile.load(infoDictionary: qualityInfo(), environment: [:])
        )
        #expect(StartupDecision.from(profile: profile) == .start(profile))
        #expect(StartupDecision.from(profile: nil) == .refuse)
    }

    @Test("missing profile refuses to load")
    func missingProfile() {
        var info = qualityInfo()
        info.removeValue(forKey: "PFClientProfile")
        #expect(ClientProfile.load(infoDictionary: info, environment: [:]) == nil)
    }

    @Test("a mismatched bundle identifier refuses to load")
    func mismatchedBundle() {
        #expect(
            ClientProfile.load(
                infoDictionary: qualityInfo(bundleID: "com.anthony.personal-flow-menubar"),
                environment: [:]
            ) == nil
        )
    }

    @Test("quality-parity state roots fail closed")
    func invalidStateRoots() {
        #expect(
            ClientProfile.load(
                infoDictionary: qualityInfo(
                    stateRoot: NSHomeDirectory() + "/.personal-flow/.quality-parity-state/mac-client"
                ), environment: [:]
            ) == nil
        )
        #expect(
            ClientProfile.load(
                infoDictionary: qualityInfo(stateRoot: "/tmp/.quality-parity-state/not-mac-client"),
                environment: [:]
            ) == nil
        )
        #expect(
            ClientProfile.load(
                infoDictionary: qualityInfo(stateRoot: "relative/.quality-parity-state/mac-client"),
                environment: [:]
            ) == nil
        )
    }

    @Test("production honours PF_DATA_DIR and defaults to the home data root")
    func productionStateRoot() throws {
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.anthony.personal-flow-menubar",
            "PFClientProfile": "production"
        ]
        let overridden = try #require(
            ClientProfile.load(
                infoDictionary: info,
                environment: ["PF_DATA_DIR": "~/pf-production-test"]
            )
        )
        #expect(overridden.stateRoot.path == NSHomeDirectory() + "/pf-production-test")

        let fallback = try #require(ClientProfile.load(infoDictionary: info, environment: [:]))
        #expect(fallback.stateRoot.path == NSHomeDirectory() + "/.personal-flow")
        #expect(fallback.baseURL.absoluteString == "http://127.0.0.1:8825")
        #expect(fallback.triggersEnabledByDefault)
        #expect(fallback.loginItemAllowed)
        #expect(fallback.isQualityParity == false)
    }
}
