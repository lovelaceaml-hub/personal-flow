import Foundation

/// The build identity injected by the target's xcconfig and Info.plist.
///
/// The app and keyboard deliberately refuse to operate with a missing, incomplete, or
/// production-looking identity. A quality-parity binary must be unmistakable in Settings,
/// in its shared container, and in every credential/notification namespace it touches.
public struct PFIdentity: Sendable, Equatable, Codable {
    public let profile: String
    public let displayName: String
    public let appBundleID: String
    public let keyboardBundleID: String
    public let appGroup: String
    public let keychainService: String
    public let keychainAccessGroup: String
    public let darwinPrefix: String
    public let sourceCommit: String
    public let sourceDirty: String

    private init(
        profile: String,
        displayName: String,
        appBundleID: String,
        keyboardBundleID: String,
        appGroup: String,
        keychainService: String,
        keychainAccessGroup: String,
        darwinPrefix: String,
        sourceCommit: String,
        sourceDirty: String
    ) {
        self.profile = profile
        self.displayName = displayName
        self.appBundleID = appBundleID
        self.keyboardBundleID = keyboardBundleID
        self.appGroup = appGroup
        self.keychainService = keychainService
        self.keychainAccessGroup = keychainAccessGroup
        self.darwinPrefix = darwinPrefix
        self.sourceCommit = sourceCommit
        self.sourceDirty = sourceDirty
    }

    /// Reads only the injected build keys. Missing or unsafe values produce no identity,
    /// which makes every namespace caller fall back to a sentinel with no profile grant.
    public init?(infoDictionary: [String: Any]) {
        func required(_ key: String) -> String? {
            guard let value = infoDictionary[key] as? String,
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            return value
        }

        guard let profile = required("PFIdentityProfile"), profile == "qualityparity",
              let displayName = required("CFBundleDisplayName"),
              let appGroup = required("PFAppGroup"),
              let keychainService = required("PFKeychainService"),
              let keychainAccessGroup = required("PFKeychainAccessGroup"),
              let darwinPrefix = required("PFDarwinPrefix"),
              let keyboardBundleID = required("PFKeyboardBundleID"),
              let appBundleID = required("PFAppBundleID")
        else { return nil }

        let identifiers = [
            appBundleID, keyboardBundleID, appGroup,
            keychainService, keychainAccessGroup, darwinPrefix
        ]
        guard identifiers.allSatisfy({ $0.contains(".qualityparity") }) else { return nil }

        self.init(
            profile: profile,
            displayName: displayName,
            appBundleID: appBundleID,
            keyboardBundleID: keyboardBundleID,
            appGroup: appGroup,
            keychainService: keychainService,
            keychainAccessGroup: keychainAccessGroup,
            darwinPrefix: darwinPrefix,
            sourceCommit: (infoDictionary["PFSourceCommit"] as? String) ?? "",
            sourceDirty: (infoDictionary["PFSourceDirty"] as? String) ?? "unknown"
        )
    }

    /// The identity visible to the running process. No identity is synthesized here: a
    /// malformed or simulator/test bundle remains unconfigured and therefore fail-closed.
    public static let current: PFIdentity? = PFIdentity(infoDictionary: Bundle.main.infoDictionary ?? [:])

    public static let unconfiguredAppGroup = "group.invalid.personalflow.unconfigured"
    public static let unconfiguredKeychainService = "invalid.personalflow.unconfigured"
    public static let unconfiguredKeychainAccessGroup = "INVALID.personalflow.unconfigured"
    public static let unconfiguredDarwinPrefix = "invalid.personalflow.unconfigured"
    public static let unconfiguredKeyboardBundleID = "invalid.personalflow.unconfigured.keyboard"

    /// A namespace-safe identity for unit tests. Every field is intentionally synthetic;
    /// none can be mistaken for a signed production or device build.
    public static func synthetic(suffix: String = "test") -> PFIdentity {
        let root = "test.qualityparity.\(suffix.isEmpty ? "test" : suffix)"
        return PFIdentity(
            profile: "\(root).profile",
            displayName: "\(root).display-name",
            appBundleID: "\(root).app",
            keyboardBundleID: "\(root).keyboard",
            appGroup: "\(root).app-group",
            keychainService: "\(root).keychain-service",
            keychainAccessGroup: "\(root).keychain-access-group",
            darwinPrefix: "\(root).darwin",
            sourceCommit: "\(root).source-commit",
            sourceDirty: "\(root).source-dirty"
        )
    }

    public func darwinName(_ event: DarwinEvent) -> String {
        "\(darwinPrefix).\(event.rawValue)"
    }
}

/// Darwin notification suffixes. The full name is supplied by the injected identity.
public enum DarwinEvent: String, CaseIterable, Sendable {
    /// keyboard → app
    case recordStart = "rec.start"
    case recordStop = "rec.stop"
    case recordCancel = "rec.cancel"
    /// app → keyboard, posted after every write
    case envelopeUpdated = "env.updated"

    private var notificationName: String {
        PFIdentity.current?.darwinName(self)
            ?? "\(PFIdentity.unconfiguredDarwinPrefix).\(rawValue)"
    }

    public func post() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(notificationName as CFString),
            nil,
            nil,
            true
        )
    }

    /// The observer is process-wide and intentionally never removed for the life of the
    /// process; `handler` may be called on an arbitrary thread.
    public func observe(_ handler: @escaping @Sendable () -> Void) {
        DarwinObserverRegistry.shared.register(name: notificationName, handler: handler)
    }
}

private final class DarwinObserverRegistry: @unchecked Sendable {
    static let shared = DarwinObserverRegistry()
    private let lock = NSLock()
    private var handlers: [String: [@Sendable () -> Void]] = [:]

    func register(name: String, handler: @escaping @Sendable () -> Void) {
        lock.lock()
        let alreadyObserving = handlers[name] != nil
        handlers[name, default: []].append(handler)
        lock.unlock()

        guard !alreadyObserving else { return }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, name, _, _ in
                guard let observer, let name else { return }
                let registry = Unmanaged<DarwinObserverRegistry>
                    .fromOpaque(observer).takeUnretainedValue()
                registry.fire(name.rawValue as String)
            },
            name as CFString,
            nil,
            .deliverImmediately
        )
    }

    private func fire(_ name: String) {
        lock.lock()
        let handlers = self.handlers[name] ?? []
        lock.unlock()
        handlers.forEach { $0() }
    }
}
