import AppKit
import PersonalFlowContracts
import SwiftUI

private struct CloudIdentity: Codable, Sendable {
    var owner: String
    var host: String?
    var account: String?
    private static let service = "app.personalflow.family.admin"
    static func load() throws -> Self? {
        guard let data = try SystemKeychainBackend().readData(service: service, account: "v1", accessGroup: nil) else { return nil }
        return try JSONDecoder().decode(Self.self, from: data)
    }
    func save() throws {
        try SystemKeychainBackend().writeData(JSONEncoder().encode(self), service: Self.service, account: "v1", accessGroup: nil)
    }
    static func create() throws -> Self {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw URLError(.cannotCreateFile) }
        return Self(owner: bytes.map { String(format:"%02x",$0) }.joined())
    }

    static func deploy(_ keys: CloudConfig) throws -> Self {
        var identity = try load() ?? create()
        try identity.save()
        guard let script = Bundle.main.url(forResource:"deploy",withExtension:"py",subdirectory:"FamilyCloud") else {
            throw SetupProblem("Missing cloud installer. Reinstall the signed Mac app.")
        }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/python3")
        process.arguments = [script.path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let payload = ["owner":identity.owner,"host":identity.host ?? "","account":identity.account ?? "",
                       "groqKey":keys.groqKey,"deepgramKey":keys.deepgramKey,
                       "anthropicKey":keys.anthropicKey,"openAIKey":keys.openAIKey]
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(payload))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let fields = try JSONDecoder().decode([String:String].self, from:data)
        guard let host = fields["host"], let account = fields["account"] else {
            switch fields["error"] {
            case "login","timeout": throw SetupProblem("Cloudflare sign-in expired. Retry and approve the browser prompt.")
            case "account": throw SetupProblem("Choose a Cloudflare login with one free Workers account.")
            case "deploy","host": throw SetupProblem("Check that your free workers.dev subdomain is active, then retry.")
            case "secret": throw SetupProblem("The provider settings could not be saved. Retry cloud setup.")
            default: throw SetupProblem("Cloud setup did not finish. Check your network and Node installation.")
            }
        }
        identity.host = host
        identity.account = account
        try identity.save()
        return identity
    }

    func send(_ action: String) async throws -> Data {
        guard let host, host.range(of: #"^pf-voice-[a-f0-9]{12}\.[a-z0-9-]{1,63}\.workers\.dev$"#, options:.regularExpression) != nil,
              let url = URL(string:"https://\(host)/admin/\(action)") else { throw SetupProblem("Set up Cloudflare first.") }
        var request = URLRequest(url:url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("Bearer \(owner)",forHTTPHeaderField:"Authorization")
        let session = URLSession(configuration:.ephemeral,delegate:NoRedirects(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let (data,response) = try await session.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw SetupProblem("Family service is unavailable. Retry in a moment.")
        }
        return data
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
private struct SetupProblem: Error {
    let text: String
    init(_ message: String) { text = message }
}
private struct CloudStats: Decodable {
    let paired: Bool
    let month: String
    let limit, spent, seconds, dictations, polishes: Int
}

struct FamilyCloudPanel: View {
    let config: CloudConfig
    @State private var running = false
    @State private var connected = false
    @State private var notice = ""
    @State private var usage: CloudStats?
    @State private var dollars: Int = 5
    @State private var code: NSImage?
    @State private var visible = false
    @State private var confirm = false
    @State private var expanded = false

    var body: some View {
        Section("Family dictation") {
            DisclosureGroup("Pair a family phone", isExpanded: $expanded) {
                if let stats = usage {
                    Label(stats.paired ? "Family phone paired" : "No phone paired",systemImage:"iphone")
                    Text("\(stats.month) UTC · \(stats.dictations) speech requests · \(stats.seconds / 60) min \(stats.seconds % 60) sec · \(stats.polishes) writing requests")
                        .font(.callout)
                    Text(String(format:"Estimated $%.3f of $%.2f",Double(stats.spent)/1e6,Double(stats.limit)/1e6))
                    HStack {
                        Stepper("Monthly estimate limit $\(dollars)", value:$dollars, in:0...100)
                        Button("Apply") { perform("limit?cents=\(dollars * 100)") }
                    }
                    Text("Set $0 to pause. Estimates cover only this phone. Provider invoices may differ.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if connected {
                    HStack {
                        Button("Show family code") { perform("invite") }
                            .buttonStyle(.borderedProminent)
                        Button("Refresh") { perform("status") }
                        Button("Revoke",role:.destructive) { confirm = true }
                    }
                    .confirmationDialog("Disconnect the family phone and cancel its invitation?",isPresented:$confirm) {
                        Button("Revoke access",role:.destructive) { perform("revoke") }
                    }
                }
                Button(connected ? "Update cloud service" : "Set up Cloudflare") { perform("setup") }
                    .disabled(!config.hasDeepgramKey || !config.hasGroqKey)
                if running { ProgressView().controlSize(.small) }
                if !notice.isEmpty { Text(notice).font(.callout).textSelection(.enabled) }
                Text("Choose your free Workers account. Setup stores your speech and writing keys in Cloudflare secrets. Audio and text pass through Cloudflare to your providers. Only pairing and usage counters are stored by the relay.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(running)
        // Reads its Keychain entry and calls Cloudflare, so only when he opens it.
        .task(id: expanded) {
            guard expanded, !connected else { return }
            if (try? CloudIdentity.load())?.host != nil {
                connected = true
                perform("status")
            }
        }
        .sheet(isPresented:$visible,onDismiss:{ code = nil }) {
            VStack(spacing:16) {
                Text("Scan family code").font(.title2.bold())
                if let code {
                    Image(nsImage:code).interpolation(.none).resizable()
                        .frame(width:300,height:300).padding(24).background(.white)
                }
                Text("Use Scan family code on the iPhone. This code works once for five minutes and replaces the previous pairing.")
                    .multilineTextAlignment(.center)
                Button("Done") { visible = false; perform("status") }
            }.padding(24).frame(width:430)
            .task {
                do { try await Task.sleep(for:.seconds(300)) } catch { return }
                visible = false
            }
        }
    }

    private func perform(_ action: String) {
        guard !running else { return }
        running = true
        notice = action == "setup" ? "Sign in to Cloudflare in the browser and approve Wrangler. Setup will continue here." : ""
        Task { @MainActor in
            defer { running = false }
            do {
                let identity: CloudIdentity
                if action == "setup" {
                    let keys = config
                    identity = try await Task.detached { try CloudIdentity.deploy(keys) }.value
                    connected = true
                } else {
                    guard let saved = try CloudIdentity.load() else { throw SetupProblem("Run cloud setup first.") }
                    identity = saved
                }
                var data = Data()
                for attempt in 0...3 {
                    do {
                        data = try await identity.send(action == "setup" ? "status" : action)
                        break
                    } catch {
                        guard action == "setup",attempt<3 else { throw error }
                        try await Task.sleep(for:.seconds(3))
                    }
                }
                if action == "invite", let host = identity.host, let value = String(data:data,encoding:.utf8),
                   value.range(of:"^[a-f0-9]{64}$",options:.regularExpression) != nil {
                    guard let image = NSImage.qrCode("pf-cloud-v1|\(host)|\(value)") else {
                        throw SetupProblem("Try creating a new code.")
                    }
                    code = image
                    visible = true
                } else {
                    let stats = try JSONDecoder().decode(CloudStats.self,from:data)
                    usage = stats
                    dollars = stats.limit/1_000_000
                    if action == "setup" { notice = "Cloud service verified. Choose Show family code." }
                }
            } catch {
                notice = (error as? SetupProblem)?.text ?? "Could not reach family dictation. Check your connection and retry."
            }
        }
    }
}
