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
    /// A dictation that goes on while the person uses other apps. Its Stop does not open Personal Flow.
    /// Optional, so an activity from an earlier version can still be read and ended.
    public var isDictation: Bool?

    public init(startedAt: Date = Date(), isDictation: Bool = false) {
        self.startedAt = startedAt
        self.isDictation = isDictation
    }
}
#endif
