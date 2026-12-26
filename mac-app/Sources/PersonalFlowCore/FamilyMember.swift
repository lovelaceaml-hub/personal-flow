import Foundation

/// Somebody in the family, from the two places that know them: the private list of phones on this Mac, which has the name,
/// and the family service, which has the usage and never a name.
public struct FamilyMember: Identifiable, Equatable, Sendable {
    /// What the service stores for a member. Money is in millionths of a dollar.
    public struct Usage: Decodable, Equatable, Sendable {
        public let id: String
        public let paired: Bool
        public let limit, spent: Int

        public init(id: String, paired: Bool, limit: Int, spent: Int) {
            (self.id, self.paired, self.limit, self.spent) = (id, paired, limit, spent)
        }
    }

    public let id: String
    public let name: String
    public let isListed: Bool
    /// Until when the app opens on that iPhone. Nil when it was never installed from here.
    public let expires: Date?
    public let usage: Usage?

    public init(id: String, name: String, isListed: Bool = true, expires: Date? = nil, usage: Usage? = nil) {
        (self.id, self.name, self.isListed, self.expires, self.usage) = (id, name, isListed, expires, usage)
    }

    /// Everyone on the list in its order, then whoever only the service knows. `folder` is the one with `phones.json`.
    public static func all(in folder: URL, usage: [Usage]) throws -> [FamilyMember] {
        struct List: Decodable {
            struct Phone: Decodable { let id, name: String }
            let phones: [Phone]
        }
        struct Receipt: Decodable { let expires_at: String }
        let file = folder.appendingPathComponent("phones.json")
        let phones = FileManager.default.fileExists(atPath: file.path)
            ? try JSONDecoder().decode(List.self, from: Data(contentsOf: file)).phones : []
        let listed = phones.map { phone in
            let receipt = (try? Data(contentsOf: folder.appendingPathComponent("phones/\(phone.id).json")))
                .flatMap { try? JSONDecoder().decode(Receipt.self, from: $0) }
            return FamilyMember(id: phone.id, name: phone.name, expires: receipt.flatMap { ISO8601DateFormatter().date(from: $0.expires_at) },
                                usage: usage.first { $0.id == phone.id })
        }
        return listed + usage.filter { one in !phones.contains { $0.id == one.id } }
            .map { FamilyMember(id: $0.id, name: "Family phone", isListed: false, usage: $0) }
    }

    /// How this member stands, in one line.
    public func line(now: Date = Date()) -> String {
        var parts: [String] = []
        if let expires {
            parts.append((expires > now ? "Works until " : "Stopped ") + expires.formatted(date: .abbreviated, time: .omitted))
        } else {
            parts.append(isListed ? "App not installed yet" : "App not updated from this Mac")
        }
        guard let usage, usage.paired else { return (parts + ["Needs a code"]).joined(separator: " · ") }
        parts.append(usage.limit == 0 ? "Paused" : "\(Self.dollars(usage.spent)) of \(Self.dollars(usage.limit)) this month")
        return parts.joined(separator: " · ")
    }

    private static func dollars(_ millionths: Int) -> String {
        (Double(millionths) / 1e6).formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }

    /// The id that add-family-phone.sh prints last.
    public static func added(in output: String) -> String? {
        output.matches(of: /Family phone ([0-9a-f]{8})/).last.map { String($0.1) }
    }
}
