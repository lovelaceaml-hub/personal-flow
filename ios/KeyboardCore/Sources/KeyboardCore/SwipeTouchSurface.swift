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
    let link: Link
    let onTap: (String, TapCalibration.Evidence?, KeyboardDocument) -> Void
    let onSwipe: ([CGPoint], KeyboardDocument) -> Void

    /// Lets the keys outside this surface type the letters still held on it first.
    @MainActor
    final class Link {
        fileprivate weak var view: TouchView?
        func flushPendingTaps() { view?.flushPendingTaps() }
        /// Whether a finger is down whose letter or swipe is not typed yet.
        var isWaiting: Bool { view?.isWaiting == true }
    }

    func makeUIView(context: Context) -> TouchView {
        let view = TouchView(frame: .zero)
        link.view = view
        return view
    }

    func updateUIView(_ view: TouchView, context: Context) {
        if view.surface?.grid.matches(grid) != true || view.surface?.swiping != swiping { view.resetTouches() }
        view.surface = self
    }

    @MainActor
    final class TouchView: UIView {
        var surface: SwipeTouchSurface?
        private var touches = TouchSequence<UITouch>()
        private let trail = CAShapeLayer()
        private let pressed = CAShapeLayer()
        private var trailFade: Task<Void, Never>?
        private var pressFade: Task<Void, Never>?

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
            for touch in newTouches.sorted(by: { $0.timestamp < $1.timestamp }) { begin(touch, at: touch.location(in: self)) }
            highlightTouches()
        }

        func begin(_ touch: UITouch, at point: CGPoint) {
            guard !touches.isGliding else { return }
            touches.takePendingForNewTouch().forEach(typeLetter)
            guard let stroke = beginStroke(at: point) else { return }
            touches.begin(touch, stroke)
        }

        func move(_ touch: UITouch, to point: CGPoint) { touches.move(touch, to: point) }

        func end(_ touch: UITouch, at point: CGPoint) {
            guard let stroke = touches.end(touch, at: point) else { return }
            finishStroke(stroke, at: point)
        }

        override func touchesMoved(_ movedTouches: Set<UITouch>, with event: UIEvent?) {
            for touch in movedTouches {
                for sample in event?.coalescedTouches(for: touch) ?? [touch] {
                    move(touch, to: sample.location(in: self))
                }
                if let tracking = touches[touch], tracking.startedGliding {
                    if pressed.path != nil { highlightTouches() }
                    drawTrail(tracking.points)
                }
            }
        }

        override func touchesEnded(_ endedTouches: Set<UITouch>, with event: UIEvent?) {
            for touch in endedTouches.sorted(by: { $0.timestamp < $1.timestamp }) { end(touch, at: touch.location(in: self)) }
            highlightTouches()
        }

        var isWaiting: Bool { touches.isWaiting }

        /// Another key went down, or this surface is about to go away. Type held letters first.
        func flushPendingTaps() {
            touches.takePending().forEach(typeLetter)
        }

        func beginStroke(at point: CGPoint) -> SwipeStroke? {
            guard let surface, surface.canTrack(), let letter = letter(at: point),
                  let hit = surface.grid.letterCell(at: point)?.hit, let document = surface.onStart() else { return nil }
            return SwipeStroke(letter: letter, document: document, start: point, hit: hit,
                               pitch: surface.grid.pitch, overlapped: !touches.isEmpty,
                               allowsGlide: surface.swiping)
        }

        func finishStroke(_ tracking: SwipeStroke, at point: CGPoint) {
            if tracking.startedGliding {
                fadeTrail()
                if let surface, let path = tracking.pathForDecoding(in: surface.grid, lift: point) {
                    surface.onSwipe(path, tracking.document)
                }
            } else if tracking.acceptsTap(at: point) {
                typeLetter(tracking)
            }
        }

        private func typeLetter(_ stroke: SwipeStroke) {
            guard let surface else { return }
            let evidence = surface.calibration == nil || stroke.overlapped ? nil :
                TapCalibration.touchEvidence(letter: stroke.letter, point: stroke.points[0], grid: surface.grid,
                                             layout: surface.typingLayout)
            surface.onTap(stroke.letter, evidence, stroke.document)
        }

        override func touchesCancelled(_ cancelledTouches: Set<UITouch>, with event: UIEvent?) {
            for touch in cancelledTouches {
                if touches.cancel(touch)?.startedGliding == true {
                    drawTrail([])
                }
            }
            highlightTouches()
        }

        private func highlightTouches() {
            let path = UIBezierPath()
            for stroke in touches.held {
                if let frame = surface?.grid.cell(for: stroke.letter, near: stroke.points[0])?.face {
                    path.append(UIBezierPath(roundedRect: frame, cornerRadius: min(10, frame.height * 0.215)))
                }
            }
            pressFade?.cancel()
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
                fade.fillMode = .forwards
                fade.isRemovedOnCompletion = false
                pressed.add(fade, forKey: "pressFade")
                pressFade = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(fade.duration)) } catch { return }
                    guard let self, !Task.isCancelled else { return }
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
            pressFade?.cancel()
            pressed.removeAnimation(forKey: "pressFade")
            pressed.path = nil
            pressed.opacity = 1
            drawTrail([])
        }

        private func drawTrail(_ points: [CGPoint]) {
            trailFade?.cancel()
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
            trailFade?.cancel()
            guard !UIAccessibility.isReduceMotionEnabled else {
                drawTrail([])
                return
            }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = trail.presentation()?.opacity ?? 1
            fade.toValue = 0
            fade.duration = 0.18
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            trail.add(fade, forKey: "trailFade")
            trailFade = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(fade.duration)) } catch { return }
                guard let self, !Task.isCancelled else { return }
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
