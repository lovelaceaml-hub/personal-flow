import Foundation
import PersonalFlowContracts

/// The key fields in Settings. Saving writes only what was typed there, so a field that never
/// loaded cannot erase its stored key.
public struct ConfigDraft {
    public typealias Field = WritableKeyPath<CloudConfig, String> & Sendable
    public static let apiKeys: [Field] = [\.openAIKey, \.anthropicKey, \.groqKey, \.deepgramKey]
    public static let sync: [Field] = [\.githubToken, \.gistID]

    private var stored: CloudConfig
    public var typed: CloudConfig

    public init(_ config: CloudConfig = CloudConfig()) {
        stored = config
        typed = config
    }

    private func isEdited(_ field: Field) -> Bool {
        trimmed(typed[keyPath: field]) != stored[keyPath: field]
    }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The stored settings changed or finally loaded. Fields without edits follow them.
    public mutating func follow(_ config: CloudConfig) {
        for field in Self.apiKeys + Self.sync where !isEdited(field) {
            typed[keyPath: field] = config[keyPath: field]
        }
        stored = config
    }

    public func apply(_ fields: [Field], to config: inout CloudConfig) {
        for field in fields where isEdited(field) { config[keyPath: field] = trimmed(typed[keyPath: field]) }
    }
}
