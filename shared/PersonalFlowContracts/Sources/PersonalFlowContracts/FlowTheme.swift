import SwiftUI

/// The colours both apps share. Set `flowTint()` once at the root of an app and use the `.tint` style
/// below it. The keyboard draws its own palette with the same accent.
public enum FlowTheme {
    /// Flow Wave teal.
    public static let accent = FlowColor(light: Color(red: 0, green: 109 / 255, blue: 112 / 255),
                                         dark: Color(red: 98 / 255, green: 216 / 255, blue: 208 / 255))
    /// Behind the white icon of a swipe action, in light and dark.
    public static let swipe = accent.light
    /// Words on a filled accent.
    public static let onAccent = FlowColor(light: .white, dark: .black)
    /// Something to fix. Always beside words, never colour alone.
    public static let attention = FlowColor(light: Color(red: 156 / 255, green: 78 / 255, blue: 0),
                                            dark: Color(red: 255 / 255, green: 179 / 255, blue: 64 / 255))
    /// The smallest side of something to tap or click. A finger needs more room than a pointer.
    #if os(iOS)
    public static let target: CGFloat = 44
    #else
    public static let target: CGFloat = 30
    #endif
    /// Something that did not work.
    public static let failure = FlowColor(light: Color(red: 190 / 255, green: 28 / 255, blue: 28 / 255),
                                          dark: Color(red: 255 / 255, green: 125 / 255, blue: 117 / 255))
    /// Behind the white icon of a swipe that deletes. The teal tint would otherwise colour it like Copy.
    public static let deleteSwipe = failure.light
}

/// One colour with a light and a dark value, readable as small text on either background.
public struct FlowColor: ShapeStyle {
    let light: Color
    let dark: Color

    public func color(for scheme: ColorScheme) -> Color { scheme == .dark ? dark : light }

    public func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        color(for: environment.colorScheme).resolve(in: environment)
    }
}

extension EnvironmentValues {
    /// The fill of a card. Each app sets the one that suits its page background.
    @Entry public var flowCard = AnyShapeStyle(.background.secondary)
}

extension View {
    /// Words, numbers or a form group on the page's card colour.
    func flowCard(padding: CGFloat = 12) -> some View { modifier(FlowCard(padding: padding)) }

    public func flowTint() -> some View { modifier(FlowTint()) }

    /// The one main action on a screen. Its label stays readable on the light teal used in dark mode.
    public func flowProminent() -> some View { modifier(FlowProminent()) }
}

private struct FlowCard: ViewModifier {
    /// Close to the system's own lists on each device.
    #if os(iOS)
    private static let radius: CGFloat = 20
    #else
    private static let radius: CGFloat = 10
    #endif
    @Environment(\.flowCard) private var fill
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(fill, in: RoundedRectangle(cornerRadius: Self.radius))
    }
}

private struct FlowTint: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.tint(FlowTheme.accent.color(for: scheme))
    }
}

private struct FlowProminent: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    #if os(macOS)
    @Environment(\.controlActiveState) private var window
    #endif

    /// Without the fill the system chooses its own label colour, so leave that alone.
    private var isFilled: Bool {
        #if os(macOS)
        isEnabled && window != .inactive
        #else
        isEnabled
        #endif
    }

    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .foregroundStyle(isFilled ? AnyShapeStyle(FlowTheme.onAccent) : AnyShapeStyle(.secondary))
    }
}
