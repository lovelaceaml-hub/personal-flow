import AppKit
import PersonalFlowContracts
import PersonalFlowCore
@testable import PersonalFlowMenuBar
import Testing

/// Each board is private to its test. The real clipboard and the real screen are never touched.
@MainActor
struct DictatedClipboardTests {
    private let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    @Test func dictatedTextIsMarkedPrivate() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        PasteboardIO.writeDictated("Water the ferns.", briefly: true, to: board)
        #expect(board.string(forType: .string) == "Water the ferns.")
        #expect(board.types?.contains(concealed) == true)
        #expect(board.types?.contains(transient) == true)

        // Text that stays there to be pasted by hand is private, but it is not gone in a moment.
        PasteboardIO.writeDictated("Water the ferns.", briefly: false, to: board)
        #expect(board.string(forType: .string) == "Water the ferns.")
        #expect(board.types?.contains(concealed) == true)
        #expect(board.types?.contains(transient) == false)
    }

    @Test func thePersonsOwnClipboardComesBackWhole() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let first = NSPasteboardItem()
        first.setString("<b>Plum jam</b>", forType: .html)
        first.setString("Plum jam", forType: .string)
        let second = NSPasteboardItem()
        second.setString("made-up secret", forType: .string)
        second.setData(Data(), forType: concealed)
        board.clearContents()
        board.writeObjects([first, second])
        let saved = PasteboardIO.snapshot(board)

        PasteboardIO.writeDictated("Water the ferns.", briefly: true, to: board)
        #expect(ClipboardRestorePolicy.decideRestore(
            saved: saved, changeCountAfterOurWrite: board.changeCount, changeCountNow: board.changeCount) == .restore)
        #expect(PasteboardIO.write(saved, to: board) == 2)

        #expect(PasteboardIO.snapshot(board).items == saved.items)
        let items = board.pasteboardItems ?? []
        #expect(items.map { $0.string(forType: .string) } == ["Plum jam", "made-up secret"])
        // Our marks are gone, and a mark that was there before is back.
        #expect(items.map { $0.types.contains(concealed) } == [false, true])
        #expect(!items.contains { $0.types.contains(transient) })
    }
}

@MainActor
struct CorrectionWatcherTests {
    /// A field whose text was corrected between the first look and the second.
    private final class Field {
        var looks = 0
        func text() -> String? {
            looks += 1
            return looks == 1 ? "Call Gregry tomorrow" : "Call Gregory tomorrow"
        }
    }

    /// `allowed` answers each time the watcher asks whether it may look.
    private func watch(allowed: [Bool]) async throws -> (found: [String], focus: Int, looks: Int) {
        let field = Field()
        var focus = 0, asked = 0, found: [String] = []
        let watcher = EditLearnWatcher(settle: .milliseconds(1), window: .milliseconds(1)) {
            focus += 1
            return { field.text() }
        }
        watcher.watchAfterPaste(pastedText: "Call Gregry tomorrow", mayRead: {
            defer { asked += 1 }
            return allowed[min(asked, allowed.count - 1)]
        }) { wrong, correct in found.append("\(wrong) → \(correct)") }
        await watcher.finished()
        return (found, focus, field.looks)
    }

    @Test func aCorrectionIsNoticedWhenReadingIsAllowed() async throws {
        let result = try await watch(allowed: [true])
        #expect(result.found == ["Gregry → Gregory"])
        #expect(result.looks == 2)
    }

    @Test func nothingIsReadWhileContextAwarenessIsOff() async throws {
        let result = try await watch(allowed: [false])
        #expect(result.found.isEmpty)
        #expect(result.focus == 0 && result.looks == 0)
    }

    @Test func turningItOffStopsAWatchThatIsRunning() async throws {
        let beforeTheFirstLook = try await watch(allowed: [true, false])
        #expect(beforeTheFirstLook.focus == 0 && beforeTheFirstLook.looks == 0)
        let betweenTheLooks = try await watch(allowed: [true, true, false])
        #expect(betweenTheLooks.looks == 1 && betweenTheLooks.found.isEmpty)
    }
}
