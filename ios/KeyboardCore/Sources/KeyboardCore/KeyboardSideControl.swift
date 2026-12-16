#if os(iOS) && canImport(SwiftUI)
import SwiftUI

/// Compact controls for choosing a one-handed keyboard width and alignment.
/// Place this in a side gutter and pass the selected mode to the keyboard layout.
public struct KeyboardSideControl: View {
    public enum Mode: Equatable, Sendable {
        case left
        case fullWidth
        case right
    }

    private let mode: Mode
    private let onModeChange: (Mode) -> Void

    public init(mode: Mode, onModeChange: @escaping (Mode) -> Void) {
        self.mode = mode
        self.onModeChange = onModeChange
    }

    public var body: some View {
        VStack(spacing: 2) {
            control(for: .left, symbol: "arrow.left.to.line", label: "One-handed keyboard on left")
            control(for: .fullWidth, symbol: "arrow.left.and.right", label: "Full-width keyboard")
            control(for: .right, symbol: "arrow.right.to.line", label: "One-handed keyboard on right")
        }
        .frame(width: 42)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keyboard width and alignment")
    }

    private func control(for selection: Mode, symbol: String, label: String) -> some View {
        Button {
            onModeChange(selection)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(mode == selection ? Color.accentColor : Color.secondary)
                .frame(width: 42, height: 44)
                .contentShape(Rectangle())
                .background {
                    if mode == selection {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.accentColor.opacity(0.13))
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(mode == selection ? .isSelected : [])
    }
}
#endif
