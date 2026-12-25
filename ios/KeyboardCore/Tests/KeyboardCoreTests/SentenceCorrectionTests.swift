import Testing
@testable import KeyboardCore

struct SentenceCorrectionTests {
    @Test func completedPhrasesUseExactUndoSpan() {
        let cases: [(String, [String], String, String, String)] = [
            ("Your going to", ["Your", "going", "to"], " ", "Your going to", "You're going to"),
            ("I hope your doing well", ["your", "doing", "well"], " ", "your doing well", "you're doing well"),
            ("their going to", ["their", "going", "to"], " ", "their going to", "they're going to"),
            ("there car is", ["there", "car", "is"], " ", "there car is", "their car is"),
            ("Your the best", ["Your", "the", "best"], "!", "Your the best", "You're the best"),
            ("its raining", ["its", "raining"], " ", "its raining", "it's raining"),
            ("it's color is", ["it's", "color", "is"], " ", "it's color is", "its color is"),
            ("you're own", ["you're", "own"], " ", "you're own", "your own"),
            ("Your welcome", ["Your", "welcome"], ".", "Your welcome", "You're welcome")
        ]
        for (before, tokens, boundary, typed, replacement) in cases {
            let result = SentenceCorrection.completed(tokens: tokens, before: before, after: nil,
                                                      boundary: boundary, personalWords: [])
            #expect(result?.typed == typed)
            #expect(result?.replacement == replacement)
        }
    }

    @Test func contractionsAreSettledByTheNextWord() {
        func result(_ text: String, last count: Int = 2) -> String? {
            SentenceCorrection.completed(tokens: text.split(separator: " ").suffix(count).map(String.init), before: text,
                                         after: "", boundary: " ", personalWords: [])?.replacement
        }
        for (text, expected) in [
            ("i think its a", "it's a"), ("Its not", "It's not"), ("Ill call", "I'll call"), ("and ill bring", "I'll bring"),
            ("Id like", "I'd like"), ("but id rather", "I'd rather"), ("Lets go", "Let's go"), ("Were going", "We're going"),
            ("Were not", "We're not"), ("Were ready", "We're ready"), ("Were having", "We're having"), ("Well be", "We'll be")
        ] { #expect(result(text) == expected, "\(text)") }
        #expect(result("its going to", last: 3) == "it's going to")
        for text in [
            "Its hard", "Its fine", "Its time", "its going", "its own", "Its screen", "he felt ill just", "the ill get", "any id like",
            "the id have", "she lets go", "Lets you", "Were you", "Were there", "Were all", "they were going", "we were not", "Were they",
            "Were these", "as well be", "Well then", "Well done"
        ] { #expect(result(text) == nil, "\(text)") }
    }

    @Test func waitsForEvidenceAndProtectsAmbiguity() {
        let cases: [(String, [String], String, String?)] = [
            ("it's color coded", ["it's", "color", "coded"], " ", nil),
            ("your welcome", ["your", "welcome"], " ", nil),
            ("your right", ["your", "right"], " ", nil),
            ("your right hand", ["your", "right", "hand"], " ", nil),
            ("your welcome gift", ["your", "welcome", "gift"], ".", nil),
            ("your running shoes", ["your", "running", "shoes"], " ", nil),
            ("their running shoes", ["their", "running", "shoes"], " ", nil),
            ("I appreciate your going to", ["your", "going", "to"], " ", nil),
            ("I appreciate their going to", ["their", "going", "to"], " ", nil),
            ("your going", ["your", "going"], " ", nil),
            ("your going to", ["your", "going", "to"], " ", "word"),
            ("your\ngoing to", ["your", "going", "to"], " ", nil),
            ("your  going to", ["your", "going", "to"], " ", nil),
            ("YOUR going to", ["YOUR", "going", "to"], " ", nil),
            ("Your Going to", ["Your", "Going", "to"], " ", nil),
            ("user@your going to", ["your", "going", "to"], " ", nil),
            ("let x = your going to", ["your", "going", "to"], " ", nil),
            ("your going to", ["your", "going", "to"], "/", nil)
        ]
        for (before, tokens, boundary, after) in cases {
            #expect(SentenceCorrection.completed(tokens: tokens, before: before, after: after,
                                                 boundary: boundary, personalWords: []) == nil)
        }
        #expect(SentenceCorrection.completed(tokens: ["your", "going", "to"], before: "your going to",
                                             after: nil, boundary: " ", personalWords: ["your"]) == nil)
    }

    @Test func alternativesRemainOptional() {
        let ranking = SentenceCorrection.ranked(for: "your", before: "your", after: nil, personalWords: [])
        #expect(ranking?.words == ["you're"])
        #expect(ranking?.confident == false)
        #expect(SentenceCorrection.ranked(for: "your", before: "your", after: nil, personalWords: ["your"]) == nil)
        #expect(SentenceCorrection.ranked(for: "your", before: "user@your", after: nil, personalWords: []) == nil)
    }

    @Test func separatesVerbsOnlyWithContext() {
        let cases: [(String, [String], String)] = [
            ("Please backup the", ["Please", "backup", "the"], "Please back up the"),
            ("Please backup the", ["backup", "the"], "back up the"),
            ("we will setup the", ["will", "setup", "the"], "will set up the"),
            ("Setup your", ["Setup", "your"], "Set up your"),
            ("you should login to", ["should", "login", "to"], "should log in to"),
            ("we should followup with", ["should", "followup", "with"], "should follow up with")
        ]
        for (before, tokens, expected) in cases {
            let result = SentenceCorrection.completed(tokens: tokens, before: before, after: nil,
                                                      boundary: " ", personalWords: [])
            #expect(result?.replacement == expected)
        }
        for (before, tokens) in [
            ("the backup plan", ["the", "backup", "plan"]),
            ("a setup for", ["a", "setup", "for"]),
            ("Please Backup the", ["Please", "Backup", "the"]),
            ("we will setup.com", ["will", "setup", "com"])
        ] {
            #expect(SentenceCorrection.completed(tokens: tokens, before: before, after: nil,
                                                  boundary: " ", personalWords: []) == nil)
        }
        #expect(SentenceCorrection.completed(tokens: ["Please", "backup", "the"], before: "Please backup the",
                                             after: nil, boundary: " ", personalWords: ["backup"]) == nil)
    }

    @Test func theirNeedsExistentialContext() {
        let result = SentenceCorrection.completed(tokens: ["Their", "are", "many"], before: "Their are many",
                                                  after: nil, boundary: " ", personalWords: [])
        #expect(result?.replacement == "There are many")
        #expect(SentenceCorrection.completed(tokens: ["their", "are", "plans"], before: "their are plans",
                                             after: nil, boundary: " ", personalWords: []) == nil)
        #expect(SentenceCorrection.completed(tokens: ["They're", "car", "is"], before: "They're car is",
                                             after: nil, boundary: " ", personalWords: [])?.replacement == "Their car is")
        #expect(SentenceCorrection.completed(tokens: ["Its", "a", "problem"], before: "Its a problem",
                                             after: nil, boundary: " ", personalWords: [])?.replacement == "It's a problem")
    }
}
