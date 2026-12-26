import AppKit
import PersonalFlowContracts
import PersonalFlowCore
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
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        // The service from before it had members does not know these requests.
        case 404 where action == "members": throw SetupProblem("The family service needs an update. Choose Update Service.")
        // Already gone.
        case 404 where action.hasPrefix("remove"): return data
        case 409: throw SetupProblem("The family service is full. Remove somebody first.")
        default: throw SetupProblem("The family service can’t be reached. Try again in a moment.")
        }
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

/// Everyone in the family with their own iPhone, limit and code, and one button to add somebody.
struct FamilyCloudPanel: View {
    let model: HubModel
    @State private var members: [FamilyMember] = []
    @State private var isOpen = false
    @State private var hasService = false
    @State private var working: String?
    @State private var notice = ""
    @State private var details = ""
    @State private var name = ""
    @State private var code: NSImage?
    @State private var removing: FamilyMember?

    private struct Members: Decodable { let members: [FamilyMember.Usage] }
    private var folder: URL { model.coordinator.database.rootDirectory }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Section("Family") {
            DisclosureGroup("Family iPhones", isExpanded: $isOpen) {
                ForEach(members) { member in row(member) }
                if hasService {
                    LabeledContent {
                        Button("Add iPhone") { add() }.disabled(trimmed.isEmpty || model.isResigning)
                    } label: {
                        TextField("Name", text: $name, prompt: Text("Name of the person")).labelsHidden()
                    }
                    Text("Connect the iPhone with a cable, unlock it and tap Trust. The app is installed, and then a code appears to scan. After that it updates by itself with yours.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(hasService ? "Update Service" : "Set Up Family Service") { setUp() }
                    .disabled(!model.config.hasDeepgramKey || !model.config.hasGroqKey)
                if let working {
                    HStack { ProgressView().controlSize(.small); Text(working).font(.callout) }
                }
                if !notice.isEmpty { Text(notice).font(.callout).textSelection(.enabled) }
                if !details.isEmpty {
                    DisclosureGroup("Details") {
                        Text(details).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                Text("Your keys stay in your own Cloudflare account and never reach a family iPhone. Sound and text pass through it to your services, and only the usage is counted. The amounts are estimates.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(working != nil)
        .onAppear {
            guard model.isPreview else { return }
            (isOpen, hasService) = (true, true)
            members = [.init(id: "0000000a", name: "Robin", expires: Date(timeIntervalSince1970: 1_925_640_000),
                             usage: .init(id: "0000000a", paired: true, limit: 5_000_000, spent: 420_000)),
                       .init(id: "0000000b", name: "Kim")]
        }
        // Reads its Keychain entry and calls Cloudflare, so only when he opens it.
        .task(id: isOpen) {
            guard isOpen, !model.isPreview else { return }
            hasService = (try? CloudIdentity.load())?.host != nil
            perform("") { try await load() }
        }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { member in
            Button("Remove", role: .destructive) { remove(member) }
        } message: { _ in
            Text("Dictation on that iPhone ends now, and the app gets no more updates or renewals. The history on it is not touched.")
        }
        .sheet(isPresented: Binding(get: { code != nil }, set: { if !$0 { code = nil } })) {
            VStack(spacing: 14) {
                Text("Scan in Personal Flow on the family iPhone").font(.headline)
                Text("In the app, open Settings, Family connection, and choose Scan Code. The code works once, for five minutes. If that iPhone is connected already, the new code takes its place.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let code {
                    Image(nsImage: code).interpolation(.none).resizable()
                        .frame(width: 240, height: 240).padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel("Family code")
                }
                Button("Done") {
                    code = nil
                    perform("") { try await load() }
                }
                .flowProminent().keyboardShortcut(.cancelAction)
            }
            .padding(24).frame(width: 360)
            .task {
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
                code = nil
            }
        }
    }

    private func row(_ member: FamilyMember) -> some View {
        LabeledContent {
            Menu("Manage") {
                Button("Show Code") { perform("Making a code…") { try await showCode(member.id) } }
                if member.isListed {
                    Button("Update App Now") { update(member) }.disabled(model.isResigning)
                }
                if let usage = member.usage {
                    Picker("Monthly Limit", selection: Binding(get: { usage.limit / 10_000 }, set: { setLimit(member.id, cents: $0) })) {
                        ForEach(Array(Set([0, 500, 1000, 2000, usage.limit / 10_000])).sorted(), id: \.self) { cents in
                            Text(cents == 0 ? "Paused" : "$\(cents / 100)").tag(cents)
                        }
                    }
                }
                Divider()
                Button("Remove…", role: .destructive) { removing = member }
            }
            .fixedSize()
        } label: {
            Text(member.name)
            Text(member.line())
        }
    }

    // MARK: What the buttons do

    private func perform(_ words: String, _ action: @escaping @MainActor () async throws -> Void) {
        guard working == nil else { return }
        (working, notice, details) = (words, "", "")
        Task { @MainActor in
            defer { working = nil }
            do { try await action() } catch {
                notice = (error as? SetupProblem)?.text ?? "That did not work. Check the connection and try again."
            }
        }
    }

    private func service(_ action: String) async throws -> Data {
        guard let identity = try CloudIdentity.load() else { throw SetupProblem("Set up the family service first.") }
        return try await identity.send(action)
    }

    /// The names show even when the service does not answer.
    private func load() async throws {
        do { members = try FamilyMember.all(in: folder, usage: []) } catch {
            throw SetupProblem("The list of family iPhones on this Mac can’t be read.")
        }
        guard hasService else { return }
        show(try await service("members"))
    }

    private func show(_ data: Data) {
        guard let usage = try? JSONDecoder().decode(Members.self, from: data).members,
              let all = try? FamilyMember.all(in: folder, usage: usage) else { return }
        members = all
    }

    private func showCode(_ id: String) async throws {
        let identity = try CloudIdentity.load()
        let invitation = String(decoding: try await service("invite?member=\(id)"), as: UTF8.self)
        guard let host = identity?.host, invitation.wholeMatch(of: /[a-f0-9]{64}/) != nil,
              let image = NSImage.qrCode("pf-cloud-v1|\(host)|\(invitation)") else { throw SetupProblem("The code could not be made. Try again.") }
        code = image
    }

    private func add() {
        let person = trimmed
        perform("Installing the app. This takes a few minutes…") {
            let (done, output) = await model.runInstaller("add-family-phone.sh", [person])
            details = output
            guard done, let id = FamilyMember.added(in: output) else {
                try? await load()
                throw SetupProblem("The app was not installed. Open Details for the reason, then choose Add iPhone again.")
            }
            (name, details) = ("", "")
            try await showCode(id)
        }
    }

    private func update(_ member: FamilyMember) {
        perform("Updating the app…") {
            let (done, output) = await model.runInstaller("resign-iphone.sh", ["--force"], phone: member.id)
            details = done ? "" : output
            notice = done ? "The app was updated." : "The app was not updated. Open Details for the reason."
            try await load()
        }
    }

    private func setLimit(_ id: String, cents: Int) {
        perform("Saving…") { show(try await service("limit?member=\(id)&cents=\(cents)")) }
    }

    private func remove(_ member: FamilyMember) {
        perform("Removing…") {
            // The access first. The list comes last, so that a failure leaves the person here to try again.
            if hasService { _ = try await service("remove?member=\(member.id)") }
            if member.isListed {
                let (done, output) = await model.runInstaller("add-family-phone.sh", ["--remove", member.id])
                details = done ? "" : output
                guard done else { throw SetupProblem("The access ended, but the iPhone is still on the list. Try again.") }
            }
            try await load()
        }
    }

    private func setUp() {
        perform("Sign in to Cloudflare in the browser and approve Wrangler. Setup goes on here.") {
            let keys = model.config
            let identity = try await Task.detached { try CloudIdentity.deploy(keys) }.value
            hasService = true
            for attempt in 0...3 {
                do {
                    show(try await identity.send("members"))
                    break
                } catch {
                    guard attempt < 3 else { throw error }
                    try await Task.sleep(for: .seconds(3))
                }
            }
            notice = "The family service is ready."
        }
    }
}
