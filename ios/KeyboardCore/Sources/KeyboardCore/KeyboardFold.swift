#if canImport(UIKit)
import SwiftUI

extension EnvironmentValues {
    /// Panels keep their controls off the hinge when this is not `.standard`.
    @Entry var keyboardArrangement = KeyboardArrangement.standard
}

/// Places its first view over the left half of the open screen and its second over the right half,
/// with nothing across the hinge. Both are as tall as the space offered, or as the taller of the two.
struct FoldSides: Layout {
    enum Fit {
        /// In line with the inner keys of the split keyboard.
        case keys
        /// Closer to the hinge, for panels that need the room.
        case panel
    }

    private let fit: Fit

    init(_ fit: Fit) { self.fit = fit }

    static func sides(_ fit: Fit, width: CGFloat) -> (left: ClosedRange<CGFloat>, right: ClosedRange<CGFloat>) {
        let open = OpenKeyboard(size: CGSize(width: width, height: 1), split: true)
        let inner: CGFloat
        switch fit {
        case .keys: inner = open.leftEnd
        case .panel: inner = open.hinge - open.margin * 0.4
        }
        return (open.margin...inner, (width - inner)...(width - open.margin))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.width ?? 0
        let side = Self.sides(fit, width: width).left
        let offer = ProposedViewSize(width: side.upperBound - side.lowerBound, height: proposal.height)
        let tallest = subviews.map { $0.sizeThatFits(offer).height }.max() ?? 0
        return CGSize(width: width, height: proposal.height.map { $0.isFinite ? max($0, tallest) : tallest } ?? tallest)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let sides = Self.sides(fit, width: bounds.width)
        for (view, side) in zip(subviews, [sides.left, sides.right]) {
            view.place(at: CGPoint(x: bounds.minX + side.lowerBound, y: bounds.minY),
                       proposal: ProposedViewSize(width: side.upperBound - side.lowerBound, height: bounds.height))
        }
    }
}

/// Full or Split, then the settings that the gear opens on other screens.
/// Drawn in the keyboard rather than as a system menu, so it stays over the left half.
struct KeyboardMoreMenu: View {
    let split: Bool
    let choose: (Bool) -> Void
    let openSettings: () -> Void
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .accessibilityHidden(true)
            FoldSides(.keys) {
                VStack(spacing: 0) {
                    row("Full", chosen: !split, action: { choose(false) }) { Image(systemName: "keyboard") }
                    Divider()
                    row("Split", chosen: split, action: { choose(true) }) { splitIcon }
                    Divider().overlay(Color.primary.opacity(0.18))
                    row("Keyboard settings", chosen: nil, action: openSettings) { Image(systemName: "gearshape") }
                }
                .background(KeyboardPalette.key(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.2), radius: 14, y: 4)
                .padding(.top, 46)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape, close)
                Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    /// The keyboard symbol with its halves apart.
    private var splitIcon: some View {
        HStack(spacing: 5) {
            half(.leading)
            half(.trailing)
        }
    }

    private func half(_ side: Alignment) -> some View {
        Image(systemName: "keyboard").fixedSize().frame(width: 12, alignment: side).clipped()
    }

    private func row<Icon: View>(_ title: LocalizedStringKey, chosen: Bool?, action: @escaping () -> Void,
                                 @ViewBuilder icon: () -> Icon) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold))
                    .opacity(chosen == true ? 1 : 0)
                Text(title).font(.body).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 8)
                icon().font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 32)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(chosen == true ? .isSelected : [])
    }
}
#endif
