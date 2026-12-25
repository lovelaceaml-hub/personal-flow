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
#endif
