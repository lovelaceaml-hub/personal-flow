import Testing
@testable import KeyboardCore

struct BoundarySearchTests {
    private func candidates(_ raw: String, before: String? = nil, after: String? = nil,
                            personal: Set<String> = [], level: CorrectionLevel = .balanced) -> [JoinedWords.Result] {
        JoinedWords.candidates(raw.lowercased(), before: before ?? raw, after: after,
                             personalWords: personal, level: level)
    }

    @Test func findsEverydayBoundaries() {
        for (raw, expected) in [
            ("keyboardswork", "keyboards work"), ("leaveearly", "leave early"),
            ("calltomorrow", "call tomorrow"), ("theupdatedfile", "the updated file"),
            ("ontheway", "on the way"), ("talkafterlunch", "talk after lunch"),
            ("atnoon", "at noon"), ("yourhelp", "your help"), ("sendthefile", "send the file")
        ] {
            #expect(candidates(raw).first?.text == expected, "\(raw)")
        }
    }

    @Test func findsCombinedEdits() {
        for (raw, expected) in [
            ("keybordswork", "keyboards work"), ("leavearly", "leave early"),
            ("onthewayy", "on the way"), ("talkaftrlunch", "talk after lunch"),
            ("calltomorow", "call tomorrow")
        ] {
            #expect(candidates(raw).contains { $0.text == expected }, "\(raw)")
        }
    }

    @Test func permitsProseCaseAndProtectsOtherTokens() {
        for raw in ["keyboardswork", "Keyboardswork", "KeyboardsWork", "KEYBOARDSWORK"] {
            #expect(candidates(raw).first?.text == "keyboards work")
        }
        #expect(candidates("keyboardswork", personal: ["keyboardswork"]).isEmpty)
        #expect(candidates("keyboardswork", before: "user@keyboardswork").isEmpty)
        #expect(candidates("keyboardswork", after: "_id").isEmpty)
        #expect(candidates("keyboardswork", before: "value = keyboardswork").isEmpty)
        #expect(candidates("keyBOARDSwork").isEmpty)
        #expect(candidates("notebook").isEmpty)
    }

    @Test func protectCompoundsWithIndependentlyCommonParts() {
        for text in ["waterfall", "housework", "birthplace", "motherboard", "newsstand",
                     "watchtower", "clubhouse", "timetable"] {
            for level in CorrectionLevel.allCases {
                #expect(candidates(text, level: level).first?.certain != true, "\(text)")
            }
        }
        #expect(candidates("worktoday").first?.text == "work today")
        #expect(candidates("worktoday").contains { $0.text == "work to day" } == false)
        #expect(candidates("keyboardswork", level: .conservative).first?.certain == false)
        #expect(candidates("keyboardswork", level: .balanced).first?.certain == true)
        #expect(candidates("keyboardswork", level: .aggressive).first?.certain == true)
    }
}
