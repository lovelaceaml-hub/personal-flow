import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("App Group storage probe")
struct AppGroupTests {
    @Test("an unusable App Group reports app_group_unavailable rather than a usable-looking path")
    func unavailableGroupIsHonest() throws {
        // NOTE (verified on this Mac 2026-08-05): containerURL(...) is NOT a reliable
        // availability test. On iOS an unentitled group id returns nil; on macOS the same
        // call returns a ~/Library/Group Containers/<id> path for a group this process was
        // never entitled to. Availability must therefore come from probe(), and the code
        // under test must never treat a non-nil URL as proof.
        let identifier = "group.app.personalflow.pff13dffad81c8.probe-test-\(UUID().uuidString)"
        let probe = AppGroup.probe(identifier: identifier)
        #expect(probe.identifier == identifier)

        if probe.isUsable {
            // macOS: the sandbox-free test process really can write there. Clean up after
            // ourselves so the probe never leaves litter in the user's Library.
            let path = try #require(probe.containerPath)
            #expect(probe.errorCode == nil)
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: path))
        } else {
            #expect(probe.errorCode == "app_group_unavailable")
            #expect(probe.detail != nil, "a failed probe must explain itself")
        }
    }

    @Test("a probe result is self-explaining and survives serialisation, pass or fail")
    func probeResultIsWellFormed() throws {
        // Deliberately does NOT probe the real group id: on the phone that is the hard gate
        // itself, and on this Mac it would create a stray ~/Library/Group Containers entry.
        // What matters here is that the RESULT — the evidence the gate is judged on —
        // always encodes, decodes, and explains itself.
        let cases: [AppGroup.Probe] = [
            .init(identifier: AppGroup.identifier, availability: .ok, containerPath: "/tmp/x", detail: nil),
            .init(identifier: AppGroup.identifier, availability: .containerMissing, containerPath: nil, detail: "no entitlement"),
            .init(identifier: AppGroup.identifier, availability: .notWritable, containerPath: "/tmp/x", detail: "EPERM")
        ]
        for probe in cases {
            let decoded = try JSONDecoder().decode(
                AppGroup.Probe.self, from: try JSONEncoder().encode(probe)
            )
            #expect(decoded == probe)
            #expect(decoded.isUsable == (decoded.errorCode == nil))
            if !decoded.isUsable {
                #expect(decoded.errorCode == "app_group_unavailable")
                #expect(decoded.detail != nil, "a failed probe must explain itself")
            }
        }
    }
}
