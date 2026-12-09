#if canImport(UIKit)
import SwiftUI
import UIKit

/// Transparent input only over the letter keys. A tracked finger may cross any key
/// without activating it. The actual SwiftUI buttons remain accessible to VoiceOver.
struct SwipeTouchSurface: UIViewRepresentable {
    let keys: [String: CGRect]
    let onStart: () -> SwipeDocument?
    let onTap: (String) -> Void
    let onSwipe: ([CGPoint], SwipeDocument) -> Void

    func makeUIView(context: Context) -> TouchView {
        TouchView(frame: .zero)
    }

    func updateUIView(_ view: TouchView, context: Context) {
        if view.surface?.keys != keys { view.resetTouches() }
        view.surface = self
    }

    @MainActor
    final class TouchView: UIView {
        private struct Tracking {
            let letter: String
            let document: SwipeDocument?
            var points: [CGPoint]
            var startedGliding = false
            var overlapped = false
        }

        var surface: SwipeTouchSurface?
        private var touches: [UITouch: Tracking] = [:]
        private let trail = CAShapeLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isMultipleTouchEnabled = true
            trail.fillColor = nil
            trail.lineWidth = 5
            trail.lineCap = .round
            trail.lineJoin = .round
            trail.strokeColor = tintColor.withAlphaComponent(0.68).cgColor
            layer.addSublayer(trail)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func tintColorDidChange() {
            super.tintColorDidChange()
            trail.strokeColor = tintColor.withAlphaComponent(0.68).cgColor
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            trail.frame = bounds
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            !UIAccessibility.isVoiceOverRunning && !UIAccessibility.isSwitchControlRunning
                && letter(at: point) != nil
        }

        override func touchesBegan(_ newTouches: Set<UITouch>, with event: UIEvent?) {
            for touch in newTouches.sorted(by: { $0.timestamp < $1.timestamp }) {
                let point = touch.location(in: self)
                guard let letter = letter(at: point) else { continue }
                let overlapping = !touches.isEmpty
                for activeTouch in Array(touches.keys) where touches[activeTouch]?.startedGliding == false {
                    touches[activeTouch]?.overlapped = true
                }
                // A second finger should never interrupt a glide already in progress.
                guard !touches.values.contains(where: \.startedGliding) else { continue }
                touches[touch] = Tracking(letter: letter, document: surface?.onStart(),
                                          points: [point], overlapped: overlapping)
            }
        }

        override func touchesMoved(_ movedTouches: Set<UITouch>, with event: UIEvent?) {
            for touch in movedTouches {
                for sample in event?.coalescedTouches(for: touch) ?? [touch] {
                    advance(touch, to: sample.location(in: self))
                }
                if let tracking = touches[touch], tracking.startedGliding, tracking.document != nil {
                    drawTrail(tracking.points)
                }
            }
        }

        override func touchesEnded(_ endedTouches: Set<UITouch>, with event: UIEvent?) {
            for touch in endedTouches.sorted(by: { $0.timestamp < $1.timestamp }) {
                let point = touch.location(in: self)
                advance(touch, to: point)
                guard let tracking = touches.removeValue(forKey: touch) else { continue }
                if tracking.startedGliding {
                    if tracking.document != nil { drawTrail([]) }
                    let lastRowEdge = surface?.keys.values.map(\.maxY).max() ?? 0
                    if point.y <= lastRowEdge + 12, bounds.insetBy(dx: -12, dy: -12).contains(point),
                       let document = tracking.document {
                        surface?.onSwipe(tracking.points, document)
                    }
                } else {
                    surface?.onTap(tracking.letter)
                }
            }
        }

        override func touchesCancelled(_ cancelledTouches: Set<UITouch>, with event: UIEvent?) {
            for touch in cancelledTouches {
                if touches.removeValue(forKey: touch)?.startedGliding == true {
                    drawTrail([])
                }
            }
        }

        func resetTouches() {
            touches.removeAll()
            drawTrail([])
        }

        private func drawTrail(_ points: [CGPoint]) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if points.isEmpty {
                trail.path = nil
            } else {
                let path = CGMutablePath()
                path.addLines(between: points)
                trail.path = path
            }
            CATransaction.commit()
        }

        private func letter(at point: CGPoint) -> String? {
            surface?.keys.first { $0.value.contains(point) }?.key
        }

        private func advance(_ touch: UITouch, to point: CGPoint) {
            guard var tracking = touches[touch], !tracking.overlapped,
                  let start = tracking.points.first, let last = tracking.points.last,
                  hypot(last.x - point.x, last.y - point.y) >= 2 else { return }
            let threshold = max(14, (surface?.keys[tracking.letter]?.width ?? 30) * 0.55)
            if !tracking.startedGliding {
                tracking.startedGliding = hypot(start.x - point.x, start.y - point.y) >= threshold
            }
            if tracking.points.count >= 256 { tracking.points.remove(at: 1) }
            tracking.points.append(point)
            touches[touch] = tracking
        }
    }
}

struct SwipeDocument: Equatable {
    let id: UUID
    let revision: Int
    let before: String?
    let after: String?

    func matches(_ current: SwipeDocument, retainingRevision: Bool = false) -> Bool {
        id == current.id && before == current.before && after == current.after
            && (!retainingRevision || revision == current.revision)
    }
}
#endif
