import Foundation
import SwiftUI
import Testing
@testable import PersonalFlowContracts

@Suite("Shared look and words")
struct FlowThemeTests {
    private func luminance(_ color: Color) -> Double {
        let c = color.resolve(in: EnvironmentValues())
        return 0.2126 * Double(c.linearRed) + 0.7152 * Double(c.linearGreen) + 0.0722 * Double(c.linearBlue)
    }

    private func contrast(_ a: Color, _ b: Color) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// The grouped page and row backgrounds on iPhone.
    @Test(arguments: [
        (ColorScheme.light, Color.white), (.light, Color(red: 242 / 255, green: 242 / 255, blue: 247 / 255)),
        (.dark, Color.black), (.dark, Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255))
    ])
    func coloursReadAsSmallText(scheme: ColorScheme, background: Color) {
        for style in [FlowTheme.accent, FlowTheme.attention, FlowTheme.failure] {
            #expect(contrast(style.color(for: scheme), background) >= 4.5)
        }
        #expect(contrast(FlowTheme.onAccent.color(for: scheme), FlowTheme.accent.color(for: scheme)) >= 4.5)
    }

    @Test func styleFollowsTheColourScheme() {
        var environment = EnvironmentValues()
        environment.colorScheme = .light
        let light = FlowTheme.accent.resolve(in: environment)
        environment.colorScheme = .dark
        #expect(light != FlowTheme.accent.resolve(in: environment))
    }

    @Test func syncAgeIsNeverARawTime() throws {
        let saved = "2026-12-23T17:00:00Z"
        let date = try #require(ISO8601DateFormatter().date(from: saved))
        #expect(FlowWords.syncAge("Never") == "Never")
        #expect(FlowWords.syncAge(saved, now: date.addingTimeInterval(5)) == "Just now")
        // Another device's clock can be ahead.
        #expect(FlowWords.syncAge(saved, now: date.addingTimeInterval(-90)) == "Just now")
        let later = FlowWords.syncAge(saved, now: date.addingTimeInterval(300))
        #expect(later.contains("5") && !later.contains("T17"))
    }
}
