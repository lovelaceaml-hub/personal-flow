import Foundation
import Observation
import PersonalFlowContracts

/// Both Personal Flow variants register the last component of their group
/// identifier as the containing app's scheme. No text or user ID goes in a link.
public enum KeyboardAppRoute: String, CaseIterable, Sendable {
    case home, settings, setup

    public static let scheme = String(AppGroup.identifier.split(separator: ".").last ?? "")

    public var url: URL {
        // The scheme is a build constant, checked against the app's Info.plist.
        URL(string: Self.scheme + "://" + rawValue)!
    }

    public init?(url: URL) {
        guard let host = url.host, let destination = Self(rawValue: host),
              url.absoluteString == destination.url.absoluteString else { return nil }
        self = destination
    }
}

/// A native Link does not supply a launch result. If the keyboard stays visible
/// after the tap, show a recovery hint. Hiding it always cancels the hint.
@MainActor @Observable
final class KeyboardAppLaunch {
    private(set) var hint: String?
    @ObservationIgnored private var pending: Task<Void, Never>?

    func requested(fullAccess: Bool, delay: Duration = .milliseconds(1600)) {
        reset()
        pending = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.pending = nil
            self.hint = fullAccess
                ? "Still here? Open Personal Flow from your Home Screen."
                : "To open the app, allow Full Access for Personal Flow in Keyboard settings."
        }
    }

    func reset() {
        pending?.cancel()
        pending = nil
        hint = nil
    }
}

#if canImport(UIKit)
import SwiftUI

/// Let SwiftUI deliver the user-initiated link directly to iOS. A custom
/// OpenURLAction on the hosting controller would intercept this request.
struct KeyboardAppLink: View {
    let destination: KeyboardAppRoute
    let dictation: KeyboardDictation
    var showTitle = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Link(destination: destination.url) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: showTitle ? 16 : 19, weight: .semibold))
                if showTitle {
                    Text("Open App")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .foregroundStyle(KeyboardPalette.accent(scheme))
            .padding(.horizontal, showTitle ? 8 : 0)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(LaunchStyle(dictation: dictation))
        .accessibilityLabel(destination == .home ? "Open Personal Flow" : "Open Personal Flow settings")
        .accessibilityHint("Leaves your draft unchanged")
        .accessibilityIdentifier("keyboard.open." + destination.rawValue)
    }

    private struct LaunchStyle: ButtonStyle {
        let dictation: KeyboardDictation

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.5 : 1)
                .onChange(of: configuration.isPressed) { _, pressed in
                    if pressed {
                        dictation.appLaunch.requested(fullAccess: dictation.hasFullAccess)
                    }
                }
        }
    }
}

struct KeyboardLaunchHint: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(message)
                .font(.caption)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Dismiss app hint")
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
    }
}
#endif
