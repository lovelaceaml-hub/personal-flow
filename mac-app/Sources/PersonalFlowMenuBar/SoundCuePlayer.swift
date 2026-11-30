import AppKit
import Foundation

@MainActor
final class SoundCuePlayer {
    enum Cue {
        case start
        case stop
        case pasted
    }

    var isEnabled: Bool = true

    private let startSound: NSSound? = NSSound(named: NSSound.Name("Tink"))
    private let stopSound: NSSound? = NSSound(named: NSSound.Name("Pop"))
    private let pastedSound: NSSound? = NSSound(named: NSSound.Name("Glass"))

    func play(_ cue: Cue) {
        guard isEnabled else { return }
        let base: NSSound?
        let volume: Float
        switch cue {
        case .start:
            base = startSound
            volume = 0.22
        case .stop:
            base = stopSound
            volume = 0.22
        case .pasted:
            base = pastedSound
            volume = 0.16
        }
        guard let copy = base?.copy() as? NSSound else { return }
        copy.volume = volume
        copy.play()
    }
}
