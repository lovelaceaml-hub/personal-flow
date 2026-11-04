import AppCore
import Foundation
import PersonalFlowContracts

/// Drives the **shipping** iPhone networking code against the **real** daemon, over the
/// real `tailscale serve` proxy, from the Mac.
///
/// What this buys: everything between "audio is on disk" and "text came back" — pairing,
/// the Keychain-shaped credential flow, the multipart body, the token header, the error
/// mapping, the spool, idempotent retry — is exercised by the same `DictateClient` and
/// `DictationSpool` the phone runs, against a daemon that is not a stub. What it cannot
/// cover is the microphone and the App Group, which need the phone; those are the manual
/// checks in docs/CHECKLISTS.md → Phase 3.
///
/// Run it with `scripts/verify-iphone-path.sh`, which mints the pairing code (loopback
/// only, by design) and cleans up the device afterwards.
///
/// Usage: VerifyPhonePath <pairing-code> <endpoint> <wav-path> <expected text…>

struct VerificationFailure: Error, CustomStringConvertible {
    let description: String
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 3 else {
    fail("usage: VerifyPhonePath <pairing-code> <endpoint> <wav-path> [expected words…]")
}
let code = arguments[0]
guard let endpoint = DaemonEndpoint(text: arguments[1]) else { fail("bad endpoint: \(arguments[1])") }
let audioURL = URL(fileURLWithPath: arguments[2])
let expected = arguments.dropFirst(3).joined(separator: " ")

// An in-memory store, never the login Keychain: this is a verification run on the Mac and
// it must not leave a credential behind on Anthony's machine. The randomized suites are
// removed explicitly because UserDefaults suites are persistent even when their names are
// not otherwise reused.
let credentialsDefaultsName = "\(AppGroup.identifier).verify-\(UUID().uuidString)"
let credentialsDefaults = UserDefaults(suiteName: credentialsDefaultsName)!
defer { credentialsDefaults.removePersistentDomain(forName: credentialsDefaultsName) }
let credentials = DeviceCredentials(
    store: InMemorySecretStore(),
    defaults: credentialsDefaults,
    identity: PFIdentity.synthetic(suffix: "verify")
)
credentials.endpoint = endpoint

let spoolDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent("pf-verify-spool-\(UUID().uuidString)", isDirectory: true)
let spool = DictationSpool(directory: spoolDirectory)
defer { try? FileManager.default.removeItem(at: spoolDirectory) }

func step(_ title: String) { print("\n== \(title)") }

// 1 — pairing, through the one unauthenticated route in the product.
step("1. Pair over the tailnet")
var client = DictateClient(credentials: credentials)
do {
    let claim = try await client.pair(code: code, deviceName: "Phase 3 verification")
    try credentials.save(claim: claim)
    client = DictateClient(credentials: credentials)
    print("   paired as device \(claim.deviceID); token length \(claim.token.count)")
    print("   DEVICE_ID=\(claim.deviceID)")           // the script revokes this afterwards
} catch let error as DictateError {
    fail("pairing refused: \(error.code) — \(error.message)")
}

// 2 — the token is really required.
step("2. The door is shut without the token")
let bareDefaultsName = "\(AppGroup.identifier).verify-bare-\(UUID().uuidString)"
let bareDefaults = UserDefaults(suiteName: bareDefaultsName)!
defer { bareDefaults.removePersistentDomain(forName: bareDefaultsName) }
let bare = DictateClient(
    credentials: DeviceCredentials(store: InMemorySecretStore(),
                                   defaults: bareDefaults,
                                   identity: PFIdentity.synthetic(suffix: "verify-bare"))
)
let bareReachability = await bare.reachability()
guard bareReachability == .notPaired else { fail("an unpaired client reported \(bareReachability)") }
print("   an unpaired client refuses to send at all")

let reachability = await client.reachability()
guard reachability == .reachable else { fail("the daemon is not reachable: \(reachability)") }
print("   reachable with the token")

// 3 — the spool, exactly as the phone uses it: audio on disk before anything is sent.
step("3. Spool the recording before sending it")
let requestID = UUID()
let audio: Data
do {
    audio = try Data(contentsOf: audioURL)
    try audio.write(to: spool.audioURL(for: requestID))
} catch {
    fail("could not stage the audio: \(error.localizedDescription)")
}
let request = DictateRequest(
    requestID: requestID,
    source: .iPhoneApp,
    audioFilename: spool.audioURL(for: requestID).lastPathComponent,
    createdAt: Date(),
    polishDeadlineMS: 0
)
guard let entry = try? spool.enqueue(request) else { fail("the spool refused the recording") }
print("   \(audio.count) bytes on disk, request \(requestID.uuidString.prefix(8))")

// 4 — the real upload.
step("4. Dictate")
let started = Date()
let response: DictateResponse
do {
    response = try await client.dictate(entry, audio: audio, audioSeconds: 4)
} catch let error as DictateError {
    fail("dictate failed: \(error.code) — \(error.message)")
}
let elapsed = Int(Date().timeIntervalSince(started) * 1000)
print("   text: \(response.text)")
print("   polished: \(response.polished)   asr: \(response.asrModel)   polish: \(response.polishModel ?? "-")")
print("   server timings ms: asr \(response.timings.asr), polish \(response.timings.polish), total \(response.timings.total)")
print("   wall clock from this process: \(elapsed) ms")
print("   HISTORY_ID=\(response.historyID)")

guard response.requestID == requestID else { fail("the daemon echoed a different request id") }
guard !response.text.isEmpty else { fail("the daemon returned empty text") }

if !expected.isEmpty {
    // Word overlap, never an exact match — the plan's test architecture is explicit that
    // transcripts are asserted loosely and LLM output only ever as invariants.
    func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    }
    let wanted = words(expected)
    let got = words(response.text)
    let overlap = Double(wanted.intersection(got).count) / Double(max(1, wanted.count))
    print("   word overlap with the reference: \(Int(overlap * 100))%")
    guard overlap >= 0.85 else {
        fail("only \(Int(overlap * 100))% of the expected words came back — expected \"\(expected)\"")
    }
}

// 5 — idempotency: the retry path must return the original, not a second dictation.
step("5. Re-send the same request id (the retry path)")
let replay: DictateResponse
do {
    replay = try await client.dictate(entry, audio: audio, audioSeconds: 4)
} catch let error as DictateError {
    fail("the retry failed: \(error.code) — \(error.message)")
}
guard replay.historyID == response.historyID else {
    fail("the retry made a NEW dictation (\(replay.historyID) vs \(response.historyID)) — "
         + "every failed upload would duplicate his history")
}
print("   same history id \(replay.historyID) — the retry is idempotent")

// 6 — the same id with different audio must be refused, not silently accepted.
step("6. Same request id, different audio")
do {
    _ = try await client.dictate(entry, audio: audio + Data([0, 1, 2, 3]), audioSeconds: 4)
    fail("a conflicting body was accepted")
} catch let error as DictateError {
    guard error.code == "request_conflict" else { fail("expected request_conflict, got \(error.code)") }
    print("   refused with request_conflict")
}

// 7 — the spool is cleared only once the answer is in hand.
step("7. Complete the spool entry")
spool.complete(requestID)
guard spool.pending().isEmpty else { fail("the spool still holds a delivered dictation") }
guard !FileManager.default.fileExists(atPath: spool.audioURL(for: requestID).path) else {
    fail("the audio outlived the dictation")
}
print("   audio and record both gone")

print("\nOK — the iPhone's upload path works against the real daemon.")
