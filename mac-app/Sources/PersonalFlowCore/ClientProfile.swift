import Foundation

/// The immutable identity of one Personal Flow client installation.
///
/// The bundle supplies the profile name and (for the quality-parity build) the isolated
/// state root. Loading is deliberately strict: a malformed or mismatched bundle refuses to
/// start rather than silently falling back to the production client.
public struct ClientProfile: Sendable, Equatable {
    public let name: String
    public let bundleID: String
    public let displayName: String
    public let processName: String
    public let baseURL: URL
    public let stateRoot: URL
    public let logSubsystem: String
    public let triggersEnabledByDefault: Bool
    public let loginItemAllowed: Bool
    public let menuBarPrefix: String
    public let sourceCommit: String
    public let sourceDirty: String

    public static let productionBundleID = "com.anthony.personal-flow-menubar"

    public static func load(
        infoDictionary: [String: Any],
        environment: [String: String]
    ) -> ClientProfile? {
        guard let name = infoDictionary["PFClientProfile"] as? String else { return nil }

        let profile: ClientProfile
        switch name {
        case "quality-parity":
            guard let stateRootString = infoDictionary["PFStateRoot"] as? String,
                  isValidQualityParityStateRoot(stateRootString) else {
                return nil
            }
            let stateRoot = URL(fileURLWithPath: stateRootString, isDirectory: true)
            profile = ClientProfile(
                name: name,
                bundleID: "com.anthony.personal-flow-menubar.quality-parity",
                displayName: "Personal Flow Quality Parity",
                processName: "Personal Flow Quality Parity",
                baseURL: URL(string: "http://127.0.0.1:8827")!,
                stateRoot: stateRoot,
                logSubsystem: "com.anthony.personal-flow-menubar.quality-parity",
                triggersEnabledByDefault: false,
                loginItemAllowed: false,
                menuBarPrefix: "QP ",
                sourceCommit: sourceValue(infoDictionary["PFSourceCommit"]),
                sourceDirty: sourceValue(infoDictionary["PFSourceDirty"])
            )

        case "production":
            profile = ClientProfile(
                name: name,
                bundleID: Self.productionBundleID,
                displayName: "Personal Flow",
                processName: "Personal Flow",
                baseURL: URL(string: "http://127.0.0.1:8825")!,
                stateRoot: productionStateRoot(environment: environment),
                logSubsystem: Self.productionBundleID,
                triggersEnabledByDefault: true,
                loginItemAllowed: true,
                menuBarPrefix: "",
                sourceCommit: sourceValue(infoDictionary["PFSourceCommit"]),
                sourceDirty: sourceValue(infoDictionary["PFSourceDirty"])
            )

        default:
            return nil
        }

        guard (infoDictionary["CFBundleIdentifier"] as? String) == profile.bundleID else {
            return nil
        }
        return profile
    }

    public var isQualityParity: Bool { name == "quality-parity" }

    public static let reservedChordKeyCodes = (
        dictate: UInt16(2), command: UInt16(14), pasteLast: UInt16(9)
    )

    private init(
        name: String,
        bundleID: String,
        displayName: String,
        processName: String,
        baseURL: URL,
        stateRoot: URL,
        logSubsystem: String,
        triggersEnabledByDefault: Bool,
        loginItemAllowed: Bool,
        menuBarPrefix: String,
        sourceCommit: String,
        sourceDirty: String
    ) {
        self.name = name
        self.bundleID = bundleID
        self.displayName = displayName
        self.processName = processName
        self.baseURL = baseURL
        self.stateRoot = stateRoot
        self.logSubsystem = logSubsystem
        self.triggersEnabledByDefault = triggersEnabledByDefault
        self.loginItemAllowed = loginItemAllowed
        self.menuBarPrefix = menuBarPrefix
        self.sourceCommit = sourceCommit
        self.sourceDirty = sourceDirty
    }

    private static func sourceValue(_ value: Any?) -> String {
        (value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "unknown"
    }

    private static func productionStateRoot(environment: [String: String]) -> URL {
        if let override = environment["PF_DATA_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(".personal-flow", isDirectory: true)
    }

    private static func isValidQualityParityStateRoot(_ value: String) -> Bool {
        guard value.hasPrefix("/"), !value.contains("/.personal-flow") else { return false }
        let components = URL(fileURLWithPath: value, isDirectory: true).pathComponents
        return Array(components.suffix(2)) == [".quality-parity-state", "mac-client"]
    }
}
