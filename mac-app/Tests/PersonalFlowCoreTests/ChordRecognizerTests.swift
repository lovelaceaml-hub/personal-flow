import Testing
@testable import PersonalFlowCore

@Suite("Reserved test chords")
struct ChordRecognizerTests {
    private let allModifiers: ChordFlags = [.control, .option, .command]

    @Test("D, E and V map to the shared actions")
    func mapsReservedChords() {
        var recognizer = ChordRecognizer()
        let keys = ClientProfile.reservedChordKeyCodes
        #expect(recognizer.recognize(keyCode: keys.dictate, flags: allModifiers, isKeyDown: true, isAutorepeat: false) == .dictateDown)
        #expect(recognizer.recognize(keyCode: keys.dictate, flags: allModifiers, isKeyDown: false, isAutorepeat: false) == .dictateUp)
        #expect(recognizer.recognize(keyCode: keys.command, flags: allModifiers, isKeyDown: true, isAutorepeat: false) == .commandDown)
        #expect(recognizer.recognize(keyCode: keys.command, flags: allModifiers, isKeyDown: false, isAutorepeat: false) == .commandUp)
        #expect(recognizer.recognize(keyCode: keys.pasteLast, flags: allModifiers, isKeyDown: true, isAutorepeat: false) == .pasteLast)
    }

    @Test("autorepeat key-downs are ignored")
    func ignoresAutorepeat() {
        var recognizer = ChordRecognizer()
        let keys = ClientProfile.reservedChordKeyCodes
        #expect(recognizer.recognize(keyCode: keys.dictate, flags: allModifiers, isKeyDown: true, isAutorepeat: true) == nil)
        #expect(recognizer.recognize(keyCode: keys.command, flags: allModifiers, isKeyDown: true, isAutorepeat: true) == nil)
        #expect(recognizer.recognize(keyCode: keys.pasteLast, flags: allModifiers, isKeyDown: true, isAutorepeat: true) == nil)
    }

    @Test("missing modifiers and the physical production modifiers are ignored")
    func rejectsUnsafeInputs() {
        var recognizer = ChordRecognizer()
        let keys = ClientProfile.reservedChordKeyCodes
        #expect(recognizer.recognize(keyCode: keys.dictate, flags: [.control, .option], isKeyDown: true, isAutorepeat: false) == nil)
        #expect(recognizer.recognize(keyCode: KeyCodes.rightCommand, flags: [.command], isKeyDown: true, isAutorepeat: false) == nil)
        #expect(recognizer.recognize(keyCode: KeyCodes.rightOption, flags: [.option], isKeyDown: true, isAutorepeat: false) == nil)
    }

    @Test("reserved key-up still fires after modifiers are released")
    func releasesWithoutModifiers() {
        var recognizer = ChordRecognizer()
        let key = ClientProfile.reservedChordKeyCodes.dictate
        #expect(recognizer.recognize(keyCode: key, flags: allModifiers, isKeyDown: true, isAutorepeat: false) == .dictateDown)
        #expect(recognizer.recognize(keyCode: key, flags: [], isKeyDown: false, isAutorepeat: false) == .dictateUp)
    }

    @Test("a reserved key-up without a preceding down is ignored")
    func ignoresUnmatchedKeyUp() {
        var recognizer = ChordRecognizer()
        #expect(recognizer.recognize(
            keyCode: ClientProfile.reservedChordKeyCodes.command,
            flags: [],
            isKeyDown: false,
            isAutorepeat: false
        ) == nil)
    }
}
