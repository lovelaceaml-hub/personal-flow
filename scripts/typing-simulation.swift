import CoreGraphics
import Foundation
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// Types prepared finger positions through this revision's typing engine and prints what it leaves in the
// field. scripts/typing-simulation.py builds, feeds and scores it. Made-up text only.
extension Bundle { static var module: Bundle { .main } }

/// The system's word list and guesses. On a Mac it stands in for the iPhone's.
@MainActor final class Checker {
  let enabled: Bool
  init(enabled: Bool) { self.enabled = enabled }
  private var known: [String: Bool] = [:], guessed: [String: [String]] = [:], completed: [String: [String]] = [:]

  #if canImport(UIKit)
  private let checker = UITextChecker()
  private func range(_ word: String) -> NSRange { NSRange(location: 0, length: word.utf16.count) }
  private func isKnown(_ word: String) -> Bool {
    checker.rangeOfMisspelledWord(in: word, range: range(word), startingAt: 0, wrap: false, language: "en_US").location == NSNotFound
  }
  private func findGuesses(_ word: String) -> [String] {
    checker.guesses(forWordRange: range(word), in: word, language: "en_US") ?? []
  }
  private func findCompletions(_ word: String) -> [String] {
    checker.completions(forPartialWordRange: range(word), in: word, language: "en_US") ?? []
  }
  #else
  private var checker: NSSpellChecker { .shared }
  private func range(_ word: String) -> NSRange { NSRange(location: 0, length: word.utf16.count) }
  private func isKnown(_ word: String) -> Bool {
    checker.checkSpelling(of: word, startingAt: 0, language: "en_US", wrap: false, inSpellDocumentWithTag: 0,
                          wordCount: nil).location == NSNotFound
  }
  private func findGuesses(_ word: String) -> [String] {
    checker.guesses(forWordRange: range(word), in: word, language: "en_US", inSpellDocumentWithTag: 0) ?? []
  }
  private func findCompletions(_ word: String) -> [String] {
    checker.completions(forPartialWordRange: range(word), in: word, language: "en_US", inSpellDocumentWithTag: 0) ?? []
  }
  #endif

  /// The keyboard asks the system again for each new word, so its answers are kept for the current word only.
  private var current = ""
  func begin(_ word: String) {
    if word != current { (current, known, guessed, completed) = (word, [:], [:], [:]) }
  }
  private func kept<T>(_ word: String, _ store: inout [String: T], _ find: (String) -> T) -> T {
    if let hit = store[word] { return hit }
    let result = find(word)
    store[word] = result
    return result
  }
  func knows(_ word: String) -> Bool {
    TypingLexicon.frequency(word) != nil || (enabled && kept(word, &known, isKnown))
  }
  func guesses(_ word: String) -> [String] { enabled ? kept(word, &guessed, findGuesses) : [] }
  func completions(_ word: String) -> [String] { enabled ? kept(word, &completed, findCompletions) : [] }
}

/// The decisions KeyboardRootView makes for a letter and for Space, in its order.
@MainActor final class Session {
  let checker: Checker, level: CorrectionLevel, id = UUID()
  let grid = KeyboardGrid(layout: .layout(for: .letters, hasGlobeKey: false),
                          size: CGSize(width: 393, height: KeyboardGrid.preferredHeight(width: 393)))
  var taps = TapCalibration()
  var text = "", token: TypedToken?, context: TypedContext?, revision = 0
  var spaceIsLast = false, bar: [String] = []

  init(checker: Checker, level: CorrectionLevel) { self.checker = checker; self.level = level }

  func start(_ before: String) { last = nil; weights = []; text = before; token = nil; context = nil; spaceIsLast = false; bar = [] }

  private var document: KeyboardDocument {
    KeyboardDocument(id: id, revision: revision, before: text, after: "", hasSelection: false)
  }

  /// Where the finger lands, given in key pitches from the middle of the key it aims at.
  func point(_ key: String, _ x: Double, _ y: Double) -> CGPoint {
    let face = grid.letters[key.lowercased()] ?? grid.rows[3].first { $0.key == .space }!.face
    return CGPoint(x: face.midX + x * grid.pitch.width, y: face.midY + y * grid.pitch.height)
  }

  /// The letter a finger types, or nil for Space.
  func letter(at point: CGPoint) -> String? { taps.letter(at: point, in: grid) ?? grid.letter(at: point) }

  private func rankedNow(_ word: String) -> TapCorrection.Ranking? {
    let context = String(text.suffix(112)), evidence = token?.evidence ?? []
    let sentence = SentenceCorrection.ranked(for: word, before: context, after: "", personalWords: [])
    #if DECODER
    return sentence ?? TapCorrection.ranked(for: word, before: context, after: "", level: level,
                                            automaticInitial: token?.automaticInitial == true, evidence: evidence,
                                            isKnownWord: checker.knows)
    #else
    guard word.count >= TapCorrection.minimumLength(for: word) else { return nil }
    return sentence
      ?? TapCorrection.ranked(for: word, before: context, after: "", candidates: checker.guesses(word), level: level,
                              automaticInitial: token?.automaticInitial == true, evidence: evidence,
                              isKnownWord: checker.knows)
    #endif
  }

  /// Space uses the answer of the last key, as TypingSpelling does when nothing changed since.
  private var last: (text: String, result: TapCorrection.Ranking?)?
  private func ranking(_ word: String) -> TapCorrection.Ranking? {
    if let last, last.text == text { return last.result }
    let result = rankedNow(word)
    last = (text, result)
    return result
  }

  /// With WEIGHTS set: each typed word, what the decoder found and how sure it was. For tuning the margins.
  var weights: [String] = []
  private func weigh(_ literal: TypedToken, _ word: String) {
    #if DECODER
    guard ProcessInfo.processInfo.environment["WEIGHTS"] != nil else { return }
    if let w = TapCorrection.weighed(word, before: String(text.suffix(112)), after: "", personalWords: [],
                                     automaticInitial: literal.automaticInitial, evidence: literal.evidence, isKnownWord: checker.knows) {
      weights.append("\(word)>\(w.readings.joined(separator: "|"))>\(w.lead)>\(w.kind)>\(w.onlyApostrophe)>\(w.mayReplace)")
    } else { weights.append("\(word)>>>>>") }
    #endif
  }

  private func refresh() {
    let context = String(text.suffix(96))
    guard let word = KeyboardPredictions.prefix(before: text, after: "") else {
      bar = KeyboardPredictions.nextWords(before: context, capitalized: false, locked: false, phrases: true)
      return
    }
    checker.begin(word)
    var automatic: String?
    let repairs = {
      let result = self.ranking(word)
      if let result, result.confident { automatic = result.words.first }
      return result?.words ?? []
    }
    #if DECODER
    bar = KeyboardPredictions.suggestionWords(
      for: word, before: context, capitalized: word.first?.isUppercase == true, index: nil, corrections: [], protected: [],
      correctionsForPrefix: repairs, completions: { self.checker.completions(word) }, phrases: true)
    #else
    bar = KeyboardPredictions.suggestionWords(
      for: word, before: context, capitalized: word.first?.isUppercase == true, index: nil, corrections: [], protected: [],
      correctionsForPrefix: repairs, guesses: { self.checker.guesses(word) },
      completions: { self.checker.completions(word) }, phrases: true)
    #endif
    if let automatic { bar = KeyboardPredictions.keepingLiteral(word, correction: automatic, in: bar) }
  }

  func tapLetter(_ letter: String, at point: CGPoint, capital: Bool) {
    let shifted = TypingBehavior.shouldCapitalizeNext(before: text, mode: .sentences)
    let output = shifted || capital ? letter.uppercased() : letter
    let evidence = TapCalibration.touchEvidence(letter: letter, point: point, grid: grid)
    let before = document
    revision += 1
    text += output
    token = TypedToken.recording(output, before: before, revision: revision, previous: token, context: context,
                                 evidence: evidence, automaticShift: shifted && !capital)
    context = nil
    spaceIsLast = false
    refresh()
  }

  func tapSpace() {
    defer { spaceIsLast = true; refresh() }
    if spaceIsLast, TypingBehavior.completesSentence(before: text, secondsSincePreviousSpace: 0.2) {
      text = text.dropLast() + ". "
      token = nil
      return
    }
    let literal = token, current = document
    var split: String?
    token = nil
    context = nil
    if let literal, literal.matches(current, beforeCursor: text),
       let word = TypingBehavior.suggestionWord(before: text, after: ""), word == literal.literal {
      weigh(literal, word)
      let result = SentenceOrTap(literal, word)
      if let edit = result.edit {
        text = text.dropLast(edit.typed.count) + edit.replacement + " "
        revision += 1
        return
      }
      if let ranking = result.ranking, !ranking.confident, ranking.words.count == 1, level != .conservative,
         ranking.words[0].contains(" "), ranking.words[0].replacingOccurrences(of: " ", with: "") == word {
        split = ranking.words[0]
      }
      if TypingLexicon.frequency(word) != nil {
        for sample in literal.evidence { taps.observe(sample, intended: sample.letter) }
      }
    }
    if let i = TypingBehavior.lowercaseI(before: text, boundary: " ") {
      text = text.dropLast(i.count) + "I" + i.dropFirst()
    }
    let typed = document
    revision += 1
    if let literal { context = TypedContext(token: literal, at: typed, before: text, revision: revision, proposedSplit: split) }
    text += " "
  }

  private func SentenceOrTap(_ literal: TypedToken, _ word: String) -> (edit: TapCorrection.Decision?, ranking: TapCorrection.Ranking?) {
    token = literal
    defer { token = nil }
    let ranking = ranking(word)
    let choice = TypedCorrection(token: literal, before: text, after: "", boundary: " ", sentence: true, protected: [],
                                 preferences: nil, level: level, ranking: ranking)
    return (choice?.edit, ranking)
  }
}

/// What the system counts against a keyboard, now and at its highest, in megabytes.
func memory() -> (now: Double, highest: Double) {
  var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
  let result = withUnsafeMutablePointer(to: &info) {
    $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
  }
  guard result == KERN_SUCCESS else { return (0, 0) }
  return (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
}
let emptyMemory = memory().now, loadStart = DispatchTime.now().uptimeNanoseconds
TypingLexicon.prepare(); SwipeContext.prepare(); PhrasePredictions.prepare()
#if !DECODER
JoinedWords.prepare()
#endif
let loadTime = Double(DispatchTime.now().uptimeNanoseconds - loadStart) / 1_000_000, loadedMemory = memory().now
let arguments = CommandLine.arguments
guard arguments.count == 4, let level = CorrectionLevel(rawValue: arguments[2]) else {
  fatalError("usage: simulation TAPS LEVEL checker|none")
}
let session = Session(checker: Checker(enabled: arguments[3] == "checker"), level: level)
var keyTimes: [Double] = [], spaceTimes: [Double] = [], person = ""
for line in try String(contentsOfFile: arguments[1], encoding: .utf8).split(separator: "\n") {
  // id, person, text already in the field, then key:x:y for each tap
  let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
  if fields[1] != person { person = fields[1]; session.taps = TapCalibration() }
  session.start(fields[2])
  var typed = "", bars: [String] = []
  for tap in fields[3].split(separator: " ") {
    let parts = tap.split(separator: ":")
    let key = String(parts[0]), point = session.point(key, Double(parts[1])!, Double(parts[2])!)
    let start = DispatchTime.now().uptimeNanoseconds
    if let letter = session.letter(at: point) {
      session.tapLetter(letter, at: point, capital: key != "space" && key == key.uppercased())
      keyTimes.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1000)
      typed += letter
    } else {
      bars.append(session.bar.joined(separator: "|"))
      session.tapSpace()
      spaceTimes.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1000)
      typed += " "
    }
  }
  print(fields[0], typed, session.text, bars.joined(separator: "/"), session.weights.joined(separator: "/"), separator: "\t")
}
for (name, times) in [("key", keyTimes.sorted()), ("space", spaceTimes.sorted())] where !times.isEmpty {
  func at(_ share: Double) -> Double { times[min(times.count - 1, Int(Double(times.count) * share))] }
  print("TIME", name, times.count, at(0.5), at(0.95), at(0.99), times.last!, separator: "\t")
}
print("LOAD", loadTime, emptyMemory, loadedMemory, memory().highest, separator: "\t")
