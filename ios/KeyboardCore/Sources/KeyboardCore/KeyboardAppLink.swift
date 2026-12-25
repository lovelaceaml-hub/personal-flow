import Foundation
import Observation
import PersonalFlowContracts

/// Both Personal Flow variants register the last component of their group
/// identifier as the containing app's scheme. No text or user ID goes in a link.
public enum KeyboardAppRoute: String, CaseIterable, Sendable {
    case home, settings, setup
    /// Starts the dictation the keyboard has just asked for in the shared storage.
    case dictate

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
    let dictation: KeyboardDictation
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Link(destination: KeyboardAppRoute.home.url) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 16, weight: .semibold))
                Text("Open App").font(.subheadline.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .lineLimit(1)
            }
            .foregroundStyle(KeyboardPalette.accent(scheme))
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(KeyboardPalette.accent(scheme).opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(LaunchStyle(dictation: dictation))
        .accessibilityLabel("Open App")
        .accessibilityHint("Opens Personal Flow at Today without changing your draft")
        .accessibilityIdentifier("keyboard.open.home")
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

/// Beside the message that the keyboard got no sound: the app opens and records this dictation instead.
/// It is a Link for the reason given above.
struct KeyboardRecordLink: View {
    let dictation: KeyboardDictation
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        if voiceOver {
            // VoiceOver opens a link without pressing it.
            link.environment(\.openURL, OpenURLAction { _ in
                request()
                return .systemAction
            })
        } else {
            link
        }
    }

    private var link: some View {
        Link(destination: KeyboardAppRoute.dictate.url) {
            Text("Open App").font(.caption.weight(.semibold)).lineLimit(1)
                .frame(minWidth: 64, minHeight: 44).contentShape(Rectangle())
        }
            .buttonStyle(PressStyle(request: request))
            .accessibilityHint("Personal Flow starts listening. Then go back to this app and keep talking.")
            .accessibilityIdentifier("keyboard.dictate.continuous")
    }

    private func request() { dictation.requestContinuousDictation() }

    private struct PressStyle: ButtonStyle {
        let request: () -> Void

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.5 : 1)
                .onChange(of: configuration.isPressed) { _, pressed in
                    if pressed { request() }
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
