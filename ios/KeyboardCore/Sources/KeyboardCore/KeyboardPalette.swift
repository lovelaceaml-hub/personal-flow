#if canImport(UIKit)
import SwiftUI

enum KeyboardPalette {
    static let teal = Color(red: 0, green: 109.0 / 255, blue: 112.0 / 255)
    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 98.0 / 255, green: 216.0 / 255, blue: 208.0 / 255) : teal
    }

    static func tray(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.115) : Color(red: 0.883, green: 0.89, blue: 0.91)
    }

    static func key(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(white: 0.285) : .white
    }
}
#endif
