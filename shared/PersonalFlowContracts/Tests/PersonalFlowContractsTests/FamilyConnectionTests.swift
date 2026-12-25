import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Family phones", .serialized)
struct FamilyConnectionTests {
    private static let host = "pf-voice-0123456789ab.example.workers.dev"
    private static let token = String(repeating: "b", count: 64)
    private let code = "pf-cloud-v1|\(host)|\(token)"
    private var family: FamilyConnection { FamilyConnection(credential: code)! }
    private var familyConfig: CloudConfig {
        var config = CloudConfig()
        config.use(family: family)
        return config
    }
    private let ownersCode = try! QRProvisioningPayload(from: CloudConfig(openAIKey: "made-up", gistID: "made-up")).encodeToString()
    private let familyBuild = AppIdentity(bundle: "app.example.flow", group: "group.app.example.flow", keychainGroup: "TEAM.app.example.flow.shared")

    /// Answers instead of the network and keeps what was asked.
    private final class Relay: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var status = 200
        nonisolated(unsafe) static var answer = Data()
        nonisolated(unsafe) static var asked: [URLRequest] = []
        static func session(_ status: Int, _ answer: String = "") -> URLSession {
            (Self.status, Self.answer, asked) = (status, Data(answer.utf8), [])
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [Relay.self]
            return URLSession(configuration: configuration)
        }
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.asked.append(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Self.answer)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    @Test("Ids come from the build, and without them they are the owner's")
    func identity() {
        #expect(AppIdentity(info: [:]) == .owner)
        #expect(AppIdentity(info: ["PFBundlePrefix": "", "PFAppGroup": "", "PFKeychainGroup": ""]) == .owner)
        #expect(AppIdentity(info: ["PFBundlePrefix": familyBuild.bundle, "PFAppGroup": familyBuild.group, "PFKeychainGroup": familyBuild.keychainGroup]) == familyBuild)
        #expect(!familyBuild.isOwners)
        // What every installed copy already uses. Another value would leave its library or keys behind.
        #expect(AppGroup.identifier == "group.com.anthony.personalflow")
        #expect(KeychainVault.defaultService == "com.anthony.personalflow.cloud")
        #expect(AppIdentity.owner.keychainGroup == "U68DJQ225F.com.anthony.personalflow.shared")
    }

    @Test("The scanned code decides the profile, and the two never mix")
    func setupCodes() throws {
        guard case .family = try PhoneSetup.read(code + "\n", on: CloudConfig(), identity: familyBuild) else { Issue.record("not a family code"); return }
        guard case .family = try PhoneSetup.read(code, on: familyConfig, identity: familyBuild) else { Issue.record("no second pairing"); return }
        guard case .owner = try PhoneSetup.read(ownersCode, on: CloudConfig(anthropicKey: "made-up"), identity: .owner) else { Issue.record("not the owner's code"); return }
        #expect(throws: PhoneSetupError.isOwnersPhone) { try PhoneSetup.read(code, on: CloudConfig(gistID: "made-up"), identity: .owner) }
        #expect(throws: PhoneSetupError.isFamilyPhone) { try PhoneSetup.read(ownersCode, on: familyConfig, identity: .owner) }
        #expect(throws: PhoneSetupError.isFamilyPhone) { try PhoneSetup.read(ownersCode, on: CloudConfig(), identity: familyBuild) }
        for bad in ["", "https://example.com", code + "|x", code.replacingOccurrences(of: ".workers.dev", with: ".example.com"),
                    code.replacingOccurrences(of: "pf-voice", with: "x@pf-voice"), String(code.dropLast()), code.replacingOccurrences(of: ".dev", with: ".dev:80")] {
            #expect(throws: PhoneSetupError.unknownCode) { try PhoneSetup.read(bad, on: CloudConfig(), identity: .owner) }
        }
    }

    @Test("A family phone has every service and no sync, and keeps its switches")
    func familyConfiguration() throws {
        var config = CloudConfig(githubToken: "x", gistID: "x", gistAESKeyBase64: "x", nearVoiceOnly: true)
        config.use(family: family)
        #expect(config.profile == .family && config.hasWritingService && config.hasDeepgramKey && !config.hasSyncConfig && config.nearVoiceOnly)
        config.offlineReady = true
        let saved = try JSONDecoder().decode(CloudConfig.self, from: JSONEncoder().encode(config))
        #expect(saved == config)
        config.use(family: nil)
        #expect(config.profile == .new && config.hasAnyTranscriptionKey && !config.hasPolishKey && config.nearVoiceOnly)
        #expect(CloudConfig(openAIKey: "x").profile == .owner)
    }

    @Test("A connection from version 3.1 through a Mac at home asks for a new code and sends nothing")
    func homeConnection() throws {
        let old = #"{"openAIKey":"family","groqKey":"family","anthropicKey":"family","deepgramKey":"family","family":{"host":"test.local","fingerprint":"\#(Self.token)","authorization":"\#(Self.token)"}}"#
        let config = try JSONDecoder().decode(CloudConfig.self, from: Data(old.utf8))
        #expect(config.profile == .new && !config.hasAnyTranscriptionKey)
    }

    @Test("Every request with a family credential goes to the relay, or nowhere")
    func routes() throws {
        for (url, path) in [("https://api.groq.com/openai/v1/audio/transcriptions", "/audio/groq"),
                            ("https://api.deepgram.com/v1/listen?model=nova-3&mip_opt_out=true", "/audio/deepgram"),
                            ("https://api.openai.com/v1/chat/completions", "/text/openai")] {
            var request = URLRequest(url: URL(string: url)!, timeoutInterval: 17)
            request.httpMethod = "POST"
            request.httpBody = Data("body".utf8)
            request.setValue("Bearer " + family.credential, forHTTPHeaderField: "Authorization")
            let turned = try #require(try FamilyRelay.turned(request))
            #expect(turned.url?.absoluteString == "https://\(Self.host)\(path)")
            #expect(turned.value(forHTTPHeaderField: "Authorization") == "Bearer " + Self.token)
            #expect(turned.timeoutInterval == 17 && turned.httpBody == request.httpBody)
        }
        var live = URLRequest(url: URL(string: "wss://api.deepgram.com/v1/listen?model=nova-3&keyterm=Mirabel%20%26%20Co&keyterm=B")!)
        live.setValue("Token " + family.credential, forHTTPHeaderField: "Authorization")
        #expect(try FamilyRelay.turned(live)?.url?.absoluteString == "https://\(Self.host)/listen?keyterm=Mirabel%20%26%20Co&keyterm=B")
        var other = URLRequest(url: URL(string: "https://api.github.com/gists")!)
        #expect(try FamilyRelay.turned(other) == nil)
        other.setValue("Bearer " + family.credential, forHTTPHeaderField: "Authorization")
        #expect(throws: CloudError.self) { try FamilyRelay.turned(other) }
    }

    @Test("Cleanup goes through the relay, and its refusals say what the person can do")
    func cleanup() async throws {
        let answer = #"{"content":[{"type":"text","text":"Done."}],"stop_reason":"end_turn","choices":[{"message":{"content":"Done."},"finish_reason":"stop"}]}"#
        func rewrite(_ session: URLSession) async throws -> String {
            try await AnthropicPolisher(transport: URLSessionCloudTransport(session: session))
                .rewriteSelection(instruction: "Shorten", selection: "It is done.", vocabularyHint: "", config: familyConfig).text
        }
        #expect(try await rewrite(Relay.session(200, answer)) == "Done.")
        #expect(!Relay.asked.isEmpty && Relay.asked.allSatisfy { $0.url?.host == Self.host })
        #expect(Relay.asked.allSatisfy { $0.value(forHTTPHeaderField: "x-api-key") == nil })
        for (status, code) in [(402, "billing"), (403, "unauthorized")] {
            do {
                _ = try await rewrite(Relay.session(status))
                Issue.record("no error")
            } catch let error as CloudError {
                #expect(error.code == code && error.message == FamilyRelay.refusal(status)?.message)
            }
            #expect(Relay.asked.allSatisfy { $0.url?.host == Self.host })
        }
        await AnthropicPolisher(transport: URLSessionCloudTransport(session: Relay.session(200))).prewarm(config: familyConfig)
        #expect(Relay.asked.map { $0.url?.absoluteString } == ["https://\(Self.host)/health"])
        #expect(Relay.asked.first?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("Pairing trades the code for this phone's own credential")
    func pairing() async throws {
        let own = String(repeating: "c", count: 64)
        let paired = try await family.pair(session: Relay.session(200, own))
        #expect(paired.authorization == own && paired.host == Self.host)
        await #expect(throws: PhoneSetupError.usedCode) { try await family.pair(session: Relay.session(403)) }
        await #expect(throws: PhoneSetupError.unreachable) { try await family.pair(session: Relay.session(200, Self.token)) }
        await #expect(throws: PhoneSetupError.unreachable) { try await family.pair(session: Relay.session(500)) }
    }
}
