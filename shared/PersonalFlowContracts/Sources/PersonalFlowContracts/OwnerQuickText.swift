import CryptoKit
import Foundation

/// Explicit local import of a single reviewed shortcut, with no network or vault access.
/// The same UUID on two devices keeps a subsequent encrypted sync idempotent.
public enum OwnerQuickText {
    public struct Request: Codable, Sendable {
        public let id: UUID
        public let trigger: String
        public let expansion: String

        public init(id: UUID, trigger: String, expansion: String) {
            self.id = id
            self.trigger = trigger
            self.expansion = expansion
        }
    }

    public enum ImportError: Error { case invalid, conflict, readback }

    @discardableResult
    public static func install(_ request: Request, in db: FlowDatabase) throws -> Bool {
        guard SnippetExpansion.isQuickTextTrigger(request.trigger),
              request.trigger.utf8.count <= 32, request.expansion.utf8.count <= 4096,
              !request.expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !request.expansion.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { throw ImportError.invalid }
        let all = db.listSnippets(includeDeleted: true)
        let id = request.id.uuidString.lowercased()
        let key = SnippetCSV.normalizedTrigger(request.trigger)
        let matches = all.filter { $0.deletedAt == nil && SnippetCSV.normalizedTrigger($0.trigger) == key }
        if let item = matches.first {
            guard matches.count == 1, item.expansion == request.expansion, item.quickText == true
            else { throw ImportError.conflict }
            return false
        }
        guard !all.contains(where: { $0.id.lowercased() == id }) else { throw ImportError.conflict }
        let entry = SnippetEntry(id: id, trigger: request.trigger, expansion: request.expansion, quickText: true)
        try db.importSnippets([entry], expected: all)
        guard db.listSnippets().contains(where: {
            $0.id == id && $0.trigger == request.trigger && $0.expansion == request.expansion && $0.quickText == true
        }) else { throw ImportError.readback }
        return true
    }

    /// Install only the exact cache file named by a local launch argument. Never
    /// accept a URL parameter, open an arbitrary path or replace a user's entry.
    public static func consumeIfRequested(in db: FlowDatabase, directory: URL,
                                          arguments: [String] = CommandLine.arguments) throws -> Bool {
        guard let position = arguments.firstIndex(of: "--pf-import-quick-text") else { return false }
        guard arguments.indices.contains(position + 1) else { throw ImportError.invalid }
        let digest = arguments[position + 1]
        let file = directory.appendingPathComponent("PFQuickText.json")
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink == false,
              (info.fileSize ?? .max) <= 16_384 else { throw ImportError.invalid }
        let data = try Data(contentsOf: file)
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest
        else { throw ImportError.invalid }
        let request = try JSONDecoder().decode(Request.self, from: data)
        try install(request, in: db)
        try FileManager.default.removeItem(at: file)
        try Data(request.id.uuidString.lowercased().utf8).write(
            to: directory.appendingPathComponent("PFQuickText.complete"), options: .atomic)
        return true
    }
}
