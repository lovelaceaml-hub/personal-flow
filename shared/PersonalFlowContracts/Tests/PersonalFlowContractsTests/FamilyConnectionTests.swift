import Foundation
import Testing
@testable import PersonalFlowContracts

struct FamilyConnectionTests {
    private let pin = String(repeating: "a", count: 64)
    private let invite = String(repeating: "b", count: 64)

    @Test func rejectsOtherPairingCodesAndExternalHosts() throws {
        let valid = "pf-family-v1|test-mac.local|\(pin)|\(invite)"
        let family = try FamilyConnection.parse(valid)
        let request = try family.request("/pair")
        #expect(request.url?.absoluteString == "https://test-mac.local:48453/pair")
        #expect(request.url?.absoluteString.contains(invite) == false)
        for bad in ["pf-provision-v1:invalid",valid + "|extra",String(valid.dropLast()),
                    valid.replacingOccurrences(of: pin, with: "xyz")] {
            #expect(throws: FamilyConnection.PairError.self) { try FamilyConnection.parse(bad) }
        }
        for host in ["example.org","mac.local@remote.local","mac.local:11","localhost","mac.local/path.local","host.local\n"] {
            #expect(throws: FamilyConnection.PairError.self) {
                try FamilyConnection.parse("pf-family-v1|\(host)|\(pin)|\(invite)")
            }
        }
    }

    @Test func cloudUsesPublicTLSAndRejectsUnrelatedDomains() throws {
        let name = "pf-voice-0123456789ab.family.workers.dev"
        let connection = try FamilyConnection.parse("pf-cloud-v1|\(name)|\(invite)")
        #expect(connection.isCloud)
        #expect(try connection.request("/listen").url?.absoluteString == "https://\(name)/listen")
        for bad in ["other.workers.dev", name + ".invalid", name + ":4040", name + "\n", "user@" + name] {
            #expect(throws: FamilyConnection.PairError.self) {
                try FamilyConnection.parse("pf-cloud-v1|\(bad)|\(invite)")
            }
        }
        var local = CloudConfig()
        local.offlineReady = true
        #expect(local.hasAnyTranscriptionKey)
        #expect(!local.hasPolishKey)
        #expect(!local.hasSyncConfig)
    }

    @Test func relayOnlyRoutesKnownProviderOperations() throws {
        #expect(try FamilyConnection.route(URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")) == "/audio/groq")
        #expect(try FamilyConnection.route(URL(string: "https://api.anthropic.com/v1/messages")) == "/text/anthropic")
        for invalid in ["https://api.github.com/gists","https://other.invalid/v1/messages",
                        "http://api.openai.com/v1/chat/completions","https://api.openai.com/v1/chat/completions?x=2"] {
            #expect(throws: FamilyConnection.PairError.self) { try FamilyConnection.route(URL(string: invalid)) }
        }
    }

    @Test func pairRecordLivesInLocalConfigAndNeverEnablesSync() throws {
        var config = CloudConfig()
        config.family = try FamilyConnection.parse("pf-family-v1|test.local|\(pin)|\(invite)")
        let copy = try JSONDecoder().decode(CloudConfig.self, from: JSONEncoder().encode(config))
        #expect(copy.family == config.family)
        #expect(!copy.hasSyncConfig)
        #expect(!copy.hasAnyTranscriptionKey)
        let legacy = try JSONDecoder().decode(CloudConfig.self, from: Data("{}".utf8))
        #expect(legacy.family == nil)
    }
}
