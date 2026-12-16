import Foundation

public struct CloudConfig {
    var family: FamilyConnection?
    init(openAIKey:String, anthropicKey:String, groqKey:String,deepgramKey:String) {}
}
@main struct LiveTest {
    static func main() async {
        do {
            let invitation = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
            let parsed = try FamilyConnection.parse(invitation)
            var invalid = parsed.fingerprint
            invalid.replaceSubrange(invalid.startIndex...invalid.startIndex,with:invalid.first == "0" ? "1":"0")
            do {
                _ = try await FamilyConnection.pair(invitation.replacingOccurrences(of: parsed.fingerprint,with:invalid))
                exit(2)
            } catch { print("Rejected incorrect pin") }
            let result = try await FamilyConnection.pair(invitation)
            guard let connection = result.family else { exit(3) }
            try await connection.check()
            print("Swift pairing and authenticated TLS passed")
            let stream = FamilySocketFactory(connection: connection).connect(request: URLRequest(url:URL(string:"wss://api.deepgram.com/v1/listen?keyterm=test")!))
            try await stream.sendData(Data(repeating:0,count:320))
            let text = try await stream.receiveText()
            guard text=="received" else { exit(4) }
            stream.close()
            print("Swift encrypted stream passed")
        } catch {
            print("Apple networking check error", (error as NSError).domain, (error as NSError).code)
            exit(1)
        }
    }
}
