#if canImport(ActivityKit) && os(iOS)
import ActivityKit
import Foundation

public struct FlowActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public var phase: String // "recording", "processing"
        public var statusText: String
        public var toneName: String
        public var expiresAt: Date

        public init(
            phase: String,
            statusText: String,
            toneName: String,
            expiresAt: Date
        ) {
            self.phase = phase
            self.statusText = statusText
            self.toneName = toneName
            self.expiresAt = expiresAt
        }
    }

    public var startedAt: Date

    public init(startedAt: Date = Date()) {
        self.startedAt = startedAt
    }
}
#endif
