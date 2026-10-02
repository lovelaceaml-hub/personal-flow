import Foundation
import Testing
@testable import PersonalFlowContracts

/// These tests read the REAL golden fixtures in `contracts/fixtures/`, not a copy, so
/// Swift can never drift away from the canon that Python and the Mac app also validate.
private enum Repo {
    /// .../personal-flow/shared/PersonalFlowContracts/Tests/PersonalFlowContractsTests/<this file>
    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()

    static func fixture(_ name: String) throws -> Data {
        let url = root.appendingPathComponent("contracts/fixtures/\(name)", isDirectory: false)
        #expect(FileManager.default.fileExists(atPath: url.path), "missing golden fixture at \(url.path)")
        return try Data(contentsOf: url)
    }
}

@Suite("App Group envelope vs the frozen golden fixture")
struct EnvelopeFixtureTests {

    @Test("appgroup_envelope.json decodes with every field intact")
    func decodesGoldenFixture() throws {
        let envelope = try ContractCoding.decoder.decode(
            Envelope<CommandPayload>.self,
            from: try Repo.fixture("appgroup_envelope.json")
        )

        #expect(envelope.version == 1)
        #expect(envelope.kind == .command)
        #expect(envelope.envelopeID == UUID(uuidString: "1246604b-5d08-4b9f-a604-053139823a99"))
        #expect(envelope.requestID == UUID(uuidString: "ed3f2ff3-7351-4510-8856-c075df224f1e"))
        #expect(envelope.revision == 1)
        #expect(envelope.owner.keyboardInstanceID == UUID(uuidString: "94c79e39-5229-4b08-ab97-c0274480321e"))
        #expect(envelope.owner.generation == 18)
        #expect(envelope.payload.sequence == 43)
        #expect(envelope.payload.action == .start)

        // 2026-07-29T15:32:11Z / 15:33:11Z — a 60-second command lifetime.
        var components = DateComponents()
        components.year = 2026; components.month = 7; components.day = 29
        components.hour = 15; components.minute = 32; components.second = 11
        components.timeZone = TimeZone(identifier: "UTC")
        let created = try #require(Calendar(identifier: .gregorian).date(from: components))
        #expect(envelope.createdAt == created)
        #expect(envelope.expiresAt.timeIntervalSince(envelope.createdAt) == 60)
    }

    @Test("the JSON key set is exactly the contract's key set")
    func keysMatchContract() throws {
        let raw = try JSONSerialization.jsonObject(with: try Repo.fixture("appgroup_envelope.json"))
        let object = try #require(raw as? [String: Any])
        #expect(Set(object.keys) == [
            "version", "kind", "envelope_id", "request_id",
            "revision", "created_at", "expires_at", "owner", "payload"
        ])
        let owner = try #require(object["owner"] as? [String: Any])
        #expect(Set(owner.keys) == ["keyboard_instance_id", "generation"])

        // Re-encoding must produce the same keys — catches a renamed CodingKey.
        let envelope = try ContractCoding.decoder.decode(
            Envelope<CommandPayload>.self, from: try Repo.fixture("appgroup_envelope.json")
        )
        let reencoded = try JSONSerialization.jsonObject(with: try ContractCoding.encoder.encode(envelope))
        let reencodedObject = try #require(reencoded as? [String: Any])
        #expect(Set(reencodedObject.keys) == Set(object.keys))
        #expect(reencodedObject["created_at"] as? String == object["created_at"] as? String)
    }

    @Test("round-trips through encode/decode unchanged")
    func roundTrips() throws {
        let original = try ContractCoding.decoder.decode(
            Envelope<CommandPayload>.self, from: try Repo.fixture("appgroup_envelope.json")
        )
        let again = try ContractCoding.decoder.decode(
            Envelope<CommandPayload>.self, from: try ContractCoding.encoder.encode(original)
        )
        #expect(again.envelopeID == original.envelopeID)
        #expect(again.requestID == original.requestID)
        #expect(again.createdAt == original.createdAt)
        #expect(again.expiresAt == original.expiresAt)
        #expect(again.owner == original.owner)
        #expect(again.payload == original.payload)
    }

    @Test("expiry is evaluated against expires_at, not created_at")
    func expiry() throws {
        let envelope = try ContractCoding.decoder.decode(
            Envelope<CommandPayload>.self, from: try Repo.fixture("appgroup_envelope.json")
        )
        #expect(envelope.isExpired(now: envelope.expiresAt.addingTimeInterval(-1)) == false)
        #expect(envelope.isExpired(now: envelope.expiresAt) == true)
        #expect(envelope.isExpired(now: envelope.expiresAt.addingTimeInterval(1)) == true)
        #expect(envelope.isExpired(now: Date()) == true) // the fixture is from the past
    }
}

@Suite("App Group container IO")
struct AppGroupIOTests {

    private func makeContainer() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("pf-appgroup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try AppGroup.createDirectories(container: url)
        return url
    }

    @Test("every payload kind survives an atomic write and read back")
    func allKindsRoundTrip() throws {
        let container = try makeContainer()
        defer { try? FileManager.default.removeItem(at: container) }

        let owner = Owner(keyboardInstanceID: UUID(), generation: 3)
        let requestID = UUID()
        let now = Date(timeIntervalSince1970: 1_785_000_000) // whole seconds — the contract has no subsecond precision

        let host = Envelope(
            kind: .hostState, requestID: nil, createdAt: now, expiresAt: now.addingTimeInterval(30), owner: owner,
            payload: HostStatePayload(
                hostSessionID: UUID(), generation: 3, state: .recording,
                heartbeatAt: now, canCapture: true
            )
        )
        try AppGroupIO.write(host, to: AppGroup.hostStateURL(container: container))
        let readHost = try AppGroupIO.read(HostStatePayload.self, from: AppGroup.hostStateURL(container: container))
        #expect(readHost.requestID == nil)          // host_state legitimately has no request
        #expect(readHost.payload == host.payload)
        #expect(readHost.payload.state == .recording)

        let result = Envelope(
            kind: .result, requestID: requestID, createdAt: now, expiresAt: now.addingTimeInterval(300), owner: owner,
            payload: ResultPayload(
                state: "done", text: "Hello there.", isPolished: true,
                source: "iphone_keyboard", errorCode: nil
            )
        )
        try AppGroupIO.write(result, to: AppGroup.resultURL(container: container, requestID: requestID))
        let readResult = try AppGroupIO.read(
            ResultPayload.self, from: AppGroup.resultURL(container: container, requestID: requestID)
        )
        #expect(readResult.payload == result.payload)

        let ack = Envelope(
            kind: .ack, requestID: requestID, createdAt: now, expiresAt: now.addingTimeInterval(300), owner: owner,
            payload: AckPayload(outcome: .inserted, at: now)
        )
        try AppGroupIO.write(ack, to: AppGroup.ackURL(container: container, requestID: requestID))
        let readAck = try AppGroupIO.read(
            AckPayload.self, from: AppGroup.ackURL(container: container, requestID: requestID)
        )
        #expect(readAck.payload == ack.payload)
    }

    @Test("rewriting host-state.json in place succeeds and leaves no temp files")
    func rewriteInPlace() throws {
        let container = try makeContainer()
        defer { try? FileManager.default.removeItem(at: container) }
        let url = AppGroup.hostStateURL(container: container)
        let owner = Owner(keyboardInstanceID: UUID(), generation: 1)
        let session = UUID()

        // The app rewrites this file on every heartbeat, so overwrite must be routine.
        for (index, state) in [HostState.foregroundReady, .recording, .interrupted, .expired].enumerated() {
            let now = Date(timeIntervalSince1970: 1_785_000_000 + Double(index))
            try AppGroupIO.write(
                Envelope(
                    kind: .hostState, requestID: nil, revision: index + 1,
                    createdAt: now, expiresAt: now.addingTimeInterval(30), owner: owner,
                    payload: HostStatePayload(
                        hostSessionID: session, generation: 1, state: state,
                        heartbeatAt: now, canCapture: state == .recording
                    )
                ),
                to: url
            )
        }

        let final = try AppGroupIO.read(HostStatePayload.self, from: url)
        #expect(final.payload.state == .expired)
        #expect(final.revision == 4)

        let leftovers = try FileManager.default
            .contentsOfDirectory(atPath: container.path)
            .filter { $0.hasPrefix(".tmp-") }
        #expect(leftovers.isEmpty, "atomic write leaked temp files: \(leftovers)")
    }

    @Test("command files sort in sequence order, and partial writes are ignored")
    func commandOrdering() throws {
        let container = try makeContainer()
        defer { try? FileManager.default.removeItem(at: container) }
        let owner = Owner(keyboardInstanceID: UUID(), generation: 7)
        let now = Date(timeIntervalSince1970: 1_785_000_000)

        // Deliberately out of order, and spanning a digit-count boundary — a naive
        // lexicographic sort without zero padding would put 10 before 9.
        for sequence in [9, 1, 10, 2] {
            let envelope = Envelope(
                kind: .command, requestID: UUID(), createdAt: now,
                expiresAt: now.addingTimeInterval(60), owner: owner,
                payload: CommandPayload(sequence: sequence, action: .start)
            )
            try AppGroupIO.write(
                envelope,
                to: AppGroup.commandURL(container: container, sequence: sequence, envelopeID: envelope.envelopeID)
            )
        }

        // A reader must never pick up a temp file mid-write.
        try Data("{ not json".utf8).write(
            to: AppGroup.directoryURL(container: container, .commands)
                .appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: false)
        )

        let sequences = try AppGroupIO.pendingCommandURLs(container: container).map {
            try AppGroupIO.read(CommandPayload.self, from: $0).payload.sequence
        }
        #expect(sequences == [1, 2, 9, 10])
    }

    @Test("an unusable App Group reports app_group_unavailable rather than a usable-looking path")
    func unavailableGroupIsHonest() throws {
        // NOTE (verified on this Mac 2026-08-05): containerURL(...) is NOT a reliable
        // availability test. On iOS an unentitled group id returns nil; on macOS the same
        // call returns a ~/Library/Group Containers/<id> path for a group this process was
        // never entitled to. Availability must therefore come from probe(), and the code
        // under test must never treat a non-nil URL as proof.
        let identity = PFIdentity.synthetic(suffix: "probe")
        let identifier = identity.appGroup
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
