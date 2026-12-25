import CoreGraphics
import Foundation
import PersonalFlowContracts
import SwiftUI
import Testing
@testable import AppCore

@Suite("App layout")
struct LayoutTests {
    private func pane(_ width: CGFloat, _ height: CGFloat, hinge: CGRect? = nil, halfOpen: Bool = false) -> PaneArrangement {
        PaneArrangement(size: CGSize(width: width, height: height), hinge: hinge, isHalfOpen: halfOpen)
    }

    @Test func anOrdinaryOrClosedPhoneShowsOnePage() {
        #expect(pane(320, 568) == .single)
        #expect(pane(390, 844) == .single)
        #expect(pane(440, 956) == .single)
        #expect(pane(466, 678) == .single)
    }

    @Test func theOpenDuoOnItsSideKeepsTheHingeClear() {
        let size = CGSize(width: 877, height: 669)
        let hinge = CGRect(x: 475.5, y: 0, width: 0, height: 669)
        let arrangement = pane(size.width, size.height, hinge: hinge)
        #expect(arrangement == .beside(leading: 463.5, gap: 24))
        let frames = arrangement.frames(in: size)
        #expect(frames.side.maxX == 463.5 && frames.main.minX == 487.5 && frames.main.maxX == size.width)
        // A wider fold gets a wider gap. Half open sideways is the same two pages, like a book.
        let wide = pane(size.width, size.height, hinge: CGRect(x: 440, y: 0, width: 80, height: 669), halfOpen: true)
        #expect(wide == .beside(leading: 456, gap: 48))
        // The tabs stand beside the right page, so only that one leaves room for them.
        let insets = arrangement.insets(beside: EdgeInsets(top: 20, leading: 0, bottom: 34, trailing: 84))
        #expect(insets.side == EdgeInsets() && insets.main.trailing == 84)
        #expect(PaneArrangement.single.insets(beside: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 84)).side.trailing == 84)
    }

    @Test func uprightShowsTwoPagesAndStacksThemHalfOpen() {
        let size = CGSize(width: 669, height: 868)
        let hinge = CGRect(x: 0, y: 420, width: 669, height: 0)
        guard case .beside = pane(size.width, size.height, hinge: hinge) else { Issue.record("Expected two pages"); return }
        let laptop = pane(size.width, size.height, hinge: hinge, halfOpen: true)
        #expect(laptop == .stacked(top: 408, gap: 24))
        let frames = laptop.frames(in: size)
        #expect(frames.main.maxY == 408 && frames.side.minY == 432 && frames.side.maxY == size.height)
    }

    @Test func theKeyboardOnAHalfOpenDuoLeavesThePageBeingTypedIn() {
        // The hinge stays where it is while the keyboard takes the lower half.
        let hinge = CGRect(x: 0, y: 420, width: 669, height: 0)
        for keyboard in [291.0, 390.0] {
            let size = CGSize(width: 669, height: 868 - keyboard)
            func arrangement(searching: Bool) -> PaneArrangement {
                PaneArrangement(size: size, hinge: hinge, isHalfOpen: true, isSearching: searching)
            }
            let search = arrangement(searching: true)
            #expect(search == .standing(top: 408, showsList: true))
            #expect(search.frames(in: size).side.height == 408 && !search.hides(list: true) && search.hides(list: false))
            #expect(!search.barIsWithItem)
            let note = arrangement(searching: false)
            #expect(note.frames(in: size).main.height == 408 && note.hides(list: true) && !note.hides(list: false))
            // Done, Cancel and Undo move up with the page.
            #expect(note.barIsWithItem)
        }
        // Without a keyboard nothing is covered, and a flat phone never stands.
        #expect(!pane(669, 868, hinge: hinge, halfOpen: true).barIsWithItem)
        #expect(pane(669, 868, hinge: hinge) == pane(669, 868, hinge: hinge))
    }

    @Test func everyLinkOpensItsPlace() {
        let places: [(String, AppPlace)] = [
            ("home", .tab(.today)), ("today", .tab(.today)), ("Records", .tab(.today, fromTop: true)),
            ("history", .tab(.today, fromTop: true)), ("notes", .tab(.scratchpad, fromTop: true)),
            ("scratchpad", .tab(.scratchpad, fromTop: true)), ("meetings", .tab(.notetaker, fromTop: true)),
            ("notetaker", .tab(.notetaker, fromTop: true)), ("library", .tab(.myVoice)), ("voice", .tab(.myVoice)),
            ("insights", .side(.insights)), ("settings", .side(.settings)), ("setup", .side(.settings))
        ]
        for (name, place) in places { #expect(AppPlace(name: name) == place) }
        // The app acts on these itself.
        #expect(AppPlace(name: "stop-flow") == nil)
        #expect(AppPlace(name: "quick-note") == nil)
    }

    @Test func everyKindOfRecordHasOnePlace() {
        for id in [FlowRecord.ID.note("a"), .dictation("a"), .meeting(UUID())] { #expect(AppTab(id).records == id.kind) }
        #expect(AppTab.allCases.compactMap(\.records).count == 3 && AppTab.myVoice.records == nil)
    }

    @Test func homeListsOnlyWhatNeedsAFix() {
        #expect(HomeAttention.items(.init()).isEmpty)
        let now = Date(timeIntervalSince1970: 1_000_000)
        let failed = HistoryItem(id: "a", source: .iPhoneNote, state: .failedRetryable, audioRelPath: "a.wav")
        let unsure = HistoryItem(id: "b", source: .iPhoneKeyboard, state: .insertionUncertain)
        #expect(HomeAttention.items(.init(waiting: [failed])).map(\.fix) == [.retry("a")])
        #expect(HomeAttention.items(.init(waiting: [unsure])).map(\.fix) == [.showRecordings])
        #expect(HomeAttention.items(.init(waiting: [failed, unsure])).first?.text == "2 recordings need attention.")
        // Keys that cannot be read are still there, so nothing asks for new ones.
        #expect(HomeAttention.items(.init(keysUnavailable: true, canTranscribe: false)).map(\.fix) == [nil])
        #expect(HomeAttention.items(.init(canTranscribe: false)).first?.fix == .settings(.provider(.openAI)))
        // A family phone has no keys of its own to add.
        #expect(HomeAttention.items(.init(canTranscribe: false, isFamilyPhone: true)).first?.fix == .settings(.family))
        #expect(HomeAttention.items(.init(isFamilyPhone: true, appExpires: now), now: now).first?.text.contains("the family’s Mac") == true)
        #expect(HomeAttention.items(.init(appExpires: now.addingTimeInterval(72 * 3600)), now: now).isEmpty)
        #expect(HomeAttention.items(.init(appExpires: now.addingTimeInterval(47 * 3600)), now: now).map(\.id) == ["renewal"])
        #expect(HomeAttention.items(.init(appExpires: now.addingTimeInterval(-60)), now: now).first?.text.contains("needs renewing") == true)
    }
}
