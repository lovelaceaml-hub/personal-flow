#if canImport(UIKit)
import SwiftUI
import UIKit

/// Transparent input only over the letter keys. A tracked finger may cross any key
/// without activating it. The actual SwiftUI buttons remain accessible to VoiceOver.
struct SwipeTouchSurface: UIViewRepresentable {
    let grid: KeyboardGrid
    let canTrack: () -> Bool
    let onStart: () -> KeyboardDocument?
    var swiping = true
    var calibration: TapCalibration? = nil
    var typingLayout: TapCalibration.Layout? = nil
    let onTap: (String, TapCalibration.Evidence?, KeyboardDocument) -> Void
    let onSwipe: ([CGPoint], KeyboardDocument) -> Void

    func makeUIView(context: Context) -> TouchView {
        TouchView(frame: .zero)
    }

    func updateUIView(_ view: TouchView, context: Context) {
        if view.surface?.grid.pitch != grid.pitch || view.surface?.swiping != swiping { view.resetTouches() }
        view.surface = self
    }

    @MainActor
    final class TouchView: UIView {
        var surface: SwipeTouchSurface?
        private var touches: [UITouch: SwipeStroke] = [:]
        private let trail = CAShapeLayer()
        private let pressed = CAShapeLayer()
        private var trailFadeGeneration = 0
        private var pressFadeGeneration = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            isMultipleTouchEnabled = true
            updateFeedbackColors()
            layer.addSublayer(pressed)
            trail.fillColor = nil
            trail.lineWidth = 5
            trail.lineCap = .round
            trail.lineJoin = .round
            registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
                (view: TouchView, _: UITraitCollection) in view.updateFeedbackColors()
            }
            layer.addSublayer(trail)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func tintColorDidChange() {
            super.tintColorDidChange()
            updateFeedbackColors()
        }

        private func updateFeedbackColors() {
            let dark = traitCollection.userInterfaceStyle == .dark
            let highContrast = traitCollection.accessibilityContrast == .high
            let tint = tintColor.resolvedColor(with: traitCollection)
            trail.strokeColor = tint.withAlphaComponent(highContrast ? 0.9 : 0.72).cgColor
            let ink = UIColor.label.resolvedColor(with: traitCollection)
            pressed.fillColor = ink.withAlphaComponent(dark ? 0.19 : (highContrast ? 0.16 : 0.105)).cgColor
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            trail.frame = bounds
            pressed.frame = bounds
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            !UIAccessibility.isVoiceOverRunning && !UIAccessibility.isSwitchControlRunning
                && letter(at: point) != nil && surface?.canTrack() == true
        }

        override func touchesBegan(_ newTouches: Set<UITouch>, with event: UIEvent?) {
            for touch in newTouches.sorted(by: { $0.timestamp < $1.timestamp }) {
                let point = touch.location(in: self)
                guard !touches.values.contains(where: \.startedGliding),
                      let stroke = beginStroke(at: point) else { continue }
                for other in Array(touches.keys) { touches[other]?.overlapped = true }
                touches[touch] = stroke
            }
            highlightTouches()
        }

        override func touchesMoved(_ movedTouches: Set<UITouch>, with event: UIEvent?) {
            guard surface?.swiping == true else { return }
            for touch in movedTouches {
                for sample in event?.coalescedTouches(for: touch) ?? [touch] {
                    touches[touch]?.advance(to: sample.location(in: self))
                }
                if let tracking = touches[touch], tracking.startedGliding {
                    if pressed.path != nil { highlightTouches() }
                    drawTrail(tracking.points)
                }
            }
        }

        override func touchesEnded(_ endedTouches: Set<UITouch>, with event: UIEvent?) {
            for touch in endedTouches.sorted(by: { $0.timestamp < $1.timestamp }) {
                let point = touch.location(in: self)
                touches[touch]?.advance(to: point)
                guard let tracking = touches.removeValue(forKey: touch) else { continue }
                finishStroke(tracking, at: point)
            }
            highlightTouches()
        }

        func beginStroke(at point: CGPoint) -> SwipeStroke? {
            guard let surface, surface.canTrack(), let letter = letter(at: point),
                  let hit = surface.grid.hitAreas[surface.grid.letter(at: point) ?? letter], let document = surface.onStart() else { return nil }
            return SwipeStroke(letter: letter, document: document, start: point, hit: hit,
                               pitch: surface.grid.pitch, overlapped: !touches.isEmpty,
                               allowsGlide: surface.swiping)
        }

        func finishStroke(_ tracking: SwipeStroke, at point: CGPoint) {
            if tracking.startedGliding {
                fadeTrail()
                if let surface, surface.swiping, let path = tracking.pathForDecoding(in: surface.grid, lift: point) {
                    surface.onSwipe(path, tracking.document)
                }
            } else if tracking.acceptsTap(at: point) {
                if let surface {
                    let evidence = surface.calibration == nil || tracking.overlapped ? nil :
                        TapCalibration.evidence(letter: tracking.letter, point: tracking.points[0], grid: surface.grid,
                                                layout: surface.typingLayout)
                    surface.onTap(tracking.letter, evidence, tracking.document)
                }
            }
        }

        override func touchesCancelled(_ cancelledTouches: Set<UITouch>, with event: UIEvent?) {
            for touch in cancelledTouches {
                if touches.removeValue(forKey: touch)?.startedGliding == true {
                    drawTrail([])
                }
            }
            highlightTouches()
        }

        private func highlightTouches() {
            let path = UIBezierPath()
            for touch in touches.values where !touch.startedGliding {
                if let frame = surface?.grid.letters[touch.letter] {
                    path.append(UIBezierPath(roundedRect: frame, cornerRadius: min(10, frame.height * 0.215)))
                }
            }
            pressFadeGeneration &+= 1
            let generation = pressFadeGeneration
            pressed.removeAnimation(forKey: "pressFade")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if path.isEmpty {
                CATransaction.commit()
                guard pressed.path != nil else { return }
                guard !UIAccessibility.isReduceMotionEnabled else {
                    pressed.path = nil
                    pressed.opacity = 1
                    return
                }
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = pressed.presentation()?.opacity ?? 1
                fade.toValue = 0
                fade.duration = 0.11
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                pressed.add(fade, forKey: "pressFade")
                DispatchQueue.main.asyncAfter(deadline: .now() + fade.duration) { [weak self] in
                    guard let self, self.pressFadeGeneration == generation else { return }
                    self.pressed.removeAnimation(forKey: "pressFade")
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.pressed.path = nil
                    self.pressed.opacity = 1
                    CATransaction.commit()
                }
                return
            }
            pressed.opacity = 1
            pressed.path = path.cgPath
            CATransaction.commit()
        }

        func resetTouches() {
            touches.removeAll()
            pressFadeGeneration &+= 1
            pressed.removeAnimation(forKey: "pressFade")
            pressed.path = nil
            pressed.opacity = 1
            drawTrail([])
        }

        private func drawTrail(_ points: [CGPoint]) {
            trailFadeGeneration &+= 1
            trail.removeAnimation(forKey: "trailFade")
            trail.opacity = 1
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

        private func fadeTrail() {
            guard trail.path != nil else { return }
            trailFadeGeneration &+= 1
            let generation = trailFadeGeneration
            guard !UIAccessibility.isReduceMotionEnabled else {
                drawTrail([])
                return
            }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = trail.presentation()?.opacity ?? 1
            fade.toValue = 0
            fade.duration = 0.18
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            trail.add(fade, forKey: "trailFade")
            DispatchQueue.main.asyncAfter(deadline: .now() + fade.duration) { [weak self] in
                guard let self, self.trailFadeGeneration == generation else { return }
                self.trail.removeAnimation(forKey: "trailFade")
                self.drawTrail([])
            }
        }

        private func letter(at point: CGPoint) -> String? {
            guard let surface else { return nil }
            return surface.calibration?.letter(at: point, in: surface.grid, layout: surface.typingLayout) ?? surface.grid.letter(at: point)
        }
    }
}
#endif
