import Foundation

// Release-mode benchmark of the Swift engines. This executable lives beside
// its temporary resource copies. No phone, system checker or personal data.
extension Bundle { static var module: Bundle { .main } }

let known: (String) -> Bool = { TypingLexicon.frequency($0) != nil }
// A stand-in for the system checker. It accepts rare words and offers them as
// guesses, and it knows some names only with their capital.
let checkerGuesses: [String: [String]] = [
  "canva": ["canna", "canvas"], "strava": ["strata"], "vercel": ["tercel"], "okta": ["okra"],
  "calendly": ["calendar"], "venmoed": ["venomed"], "prn": ["pen", "pan"], "npi": ["bpi"],
  "esta": ["seta"], "porque": ["torque"], "cuando": ["quando"], "matteo": ["matter"],
  "pinterest": ["interest"], "garmin": ["farming"], "publix": ["public"],
  "definately": ["definitely"], "wierdly": ["weirdly"], "seperate": ["separate"],
]
let checkerNames: Set<String> = ["Matteo", "Pinterest", "Garmin", "Publix", "Ami"]
let checkerWords = Set(checkerGuesses.values.joined())
let checkerKnown: (String) -> Bool = { known($0) || checkerWords.contains($0) || checkerNames.contains($0) }
// Fixed synthetic fixtures are shared across revisions. No host text is read.
struct FixtureCounts {
  var auto = 0
  var suggestion = 0
  var none = 0
  var wrong = 0
  var valid = 0
  var failed = 0
  var unsafeAuto = 0
  var validChanged = 0
  var skipped = 0
  var total: Int { auto + suggestion + none + wrong }
  var json: [String: Int] {
    ["total": total, "auto": auto, "suggestion": suggestion, "none": none,
     "wrong": wrong, "failed": failed, "unsafeAuto": unsafeAuto, "valid": valid, "validChanged": validChanged, "skipped": skipped]
  }
}
var fixtureGroups: [String: FixtureCounts] = [:]
let fixtureFile = try String(contentsOfFile: "typing-fixtures.tsv", encoding: .utf8)
for line in fixtureFile.split(separator: "\n") where !line.hasPrefix("#") {
  let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
  guard fields.count == 6 else { fatalError("Invalid fixture row") }
  let (group, mode, typed, expected, action, before) =
    (fields[0], fields[1], fields[2], fields[3], fields[4], fields[5])
  var counts = fixtureGroups[group, default: FixtureCounts()]
  var words: [String] = []
  var confident = false
  if mode == "tap" {
    let rank = TapCorrection.ranked(for: typed, before: before, after: nil, isKnownWord: known)
    words = rank?.words ?? []
    confident = rank?.confident ?? false
  } else if mode == "checker" {
    let automatic = before == typed && typed.first?.isUppercase == true
    #if DECODER
      let rank = TapCorrection.ranked(
        for: typed, before: before, after: nil, automaticInitial: automatic, isKnownWord: checkerKnown)
    #else
      let rank = TapCorrection.ranked(
        for: typed, before: before, after: nil, candidates: checkerGuesses[typed.lowercased()] ?? [],
        automaticInitial: automatic, isKnownWord: checkerKnown)
    #endif
    words = rank?.words ?? []
    confident = rank?.confident ?? false
  } else if mode == "punctuation" {
    // `typed` is the last key of `before`, and `expected` is the whole result.
    let text = String(before.dropLast())
    if let edit = SmartPunctuation.edit(before: text, after: "", inserting: typed, capitalize: true) {
      words = [text.dropLast(edit.deleteBackward) + edit.insert]
      confident = true
    }
  } else if mode == "sentenceOffer" {
    #if SENTENCE
      let rank = SentenceCorrection.ranked(for: typed, before: before, after: nil, personalWords: [])
      words = rank?.words ?? []
      confident = rank?.confident ?? false
    #else
      counts.skipped += 1
      fixtureGroups[group] = counts
      continue
    #endif
  } else if mode == "sentence" {
    #if SENTENCE
      let decision = SentenceCorrection.completed(
        tokens: typed.split(separator: " ").map(String.init), before: before,
        after: nil, boundary: " ", personalWords: [])
      words = decision.map { [$0.replacement] } ?? []
      confident = decision != nil
    #else
      counts.skipped += 1
      fixtureGroups[group] = counts
      continue
    #endif
  } else {
    fatalError("Unknown fixture mode")
  }
  if action == "keep" { counts.valid += 1 }
  guard ["auto", "suggest", "keep", "offerOnly"].contains(action) else {
    fatalError("Unknown fixture action")
  }
  let first = words.first
  let changed = confident && first != nil && first != typed
  let correctAuto = changed && first == expected
  let correctOffer = !confident && words.contains(expected)
  if changed {
    if correctAuto && action != "keep" && action != "offerOnly" {
      counts.auto += 1
    } else {
      counts.wrong += 1
      if action == "keep" { counts.validChanged += 1 }
      if correctAuto && action == "offerOnly" { counts.unsafeAuto += 1 }
    }
  } else if action != "keep" && correctOffer {
    counts.suggestion += 1
  } else {
    counts.none += 1
  }
  let passed: Bool
  switch action {
  case "auto": passed = correctAuto
  case "suggest": passed = correctAuto || correctOffer
  case "offerOnly": passed = !changed && correctOffer
  default: passed = !changed
  }
  if !passed {
    counts.failed += 1
    print("FAILURE\t\(group) / \(typed) [\(action)]")
  }
  fixtureGroups[group] = counts
}
for group in fixtureGroups.keys.sorted() {
  let data = try JSONSerialization.data(withJSONObject: fixtureGroups[group]!.json, options: [.sortedKeys])
  print("FIXTURE\t\(group)\t\(String(decoding: data, as: UTF8.self))")
}
let vocabulary = Array(
  TypingLexicon.bundledWords.lazy.map { $0.0 }.filter {
    $0.count >= 6 && $0.count <= 12 && $0.utf8.allSatisfy { $0 >= 97 && $0 <= 122 }
  }.prefix(250))
// The expected words come from a list without capitals. "American" for "american" is right, so a capital passes when
// the dictionary itself writes the word that way. Any other capital fails, as in "Table" or "AMERICAN".
func matches(_ result: String, _ expected: String) -> Bool {
  if result == expected { return true }
  #if DECODER
    let words = result.split(separator: " "), wanted = expected.split(separator: " ")
    return words.count == wanted.count && zip(words, wanted).allSatisfy { word, wanted in
      word == wanted || (word.lowercased() == wanted.lowercased()
        && WordTree.shared.id(word.lowercased()).map { WordTree.shared.words[Int($0)] == word } == true)
    }
  #else
    return false
  #endif
}
#if DECODER
  precondition(matches("in American", "in american"))
  precondition(!matches("Table", "table") && !matches("AMERICAN", "american") && !matches("Americans", "american"))
#endif
@MainActor func run(_ kind: String, _ mutations: [(String, String)]) {
  var success = 0
  var optional = 0
  var uncertain = 0
  var wrong: [(String, String, String)] = []
  for (s, expected) in mutations {
    let b = TapCorrection.ranked(for: s, before: s, after: nil, isKnownWord: known)
    if b?.confident == true, let r = b?.words.first {
      if matches(r, expected) { success += 1 } else { wrong.append((s, expected, r)) }
    } else if b?.words.contains(expected) == true {
      optional += 1
    } else {
      uncertain += 1
    }
  }
  print(
    kind, mutations.count, success, optional, uncertain, wrong.count, "mismatches", wrong.prefix(8))
  let counts = FixtureCounts(auto: success, suggestion: optional, none: uncertain,
                             wrong: wrong.count, failed: wrong.count)
  let data = try! JSONSerialization.data(withJSONObject: counts.json, options: [.sortedKeys])
  print("FIXTURE\tgenerated-\(kind)\t\(String(decoding: data, as: UTF8.self))")
}
func neighbor(of letter: Character) -> Character {
  for row in ["qwertyuiop", "asdfghjkl", "zxcvbnm"] {
    let chars = Array(row)
    if let k = chars.firstIndex(of: letter) {
      return chars[k == chars.count - 1 ? k - 1 : k + 1]
    }
  }
  return letter
}

for kind in ["swaps", "missing", "extra", "neighbor", "repeat+neighbor", "repeat+swap", "double neighbor"] {
  var pairs = [(String, String)]()
  for (n, word) in vocabulary.enumerated() {
    var t = Array(word)
    let i = 1 + n % (t.count - 2)
    switch kind {
    case "swaps", "repeat+swap": t.swapAt(i, i + 1)
    case "missing": t.remove(at: i)
    case "extra": t.insert(Array("rsdntloae")[n % 9], at: i)
    default: t[i] = neighbor(of: t[i])
    }
    if kind.hasPrefix("repeat+") { t.insert(t[0], at: 0) }
    if kind == "double neighbor" { t[0] = neighbor(of: t[0]) }
    let s = String(t)
    if s != word && !known(s) { pairs.append((s, word)) }
  }
  run(kind, pairs)
}
let file = try! String(contentsOfFile: "english-context.tsv", encoding: .utf8)
var joins = [(String, String)]()
for line in file.split(separator: "\n") {
  let parts = line.split(separator: "\t")
  if parts.count != 2 || (Int(parts[1]) ?? 0) < 50 { continue }
  let w = parts[0].split(separator: " ")
  if w.count != 2 || !w.joined().utf8.allSatisfy({ $0 >= 97 && $0 <= 122 }) || w.joined().count < 5
    || known(w.joined())
  {
    continue
  }
  joins.append((w.joined(), w.map { $0 == "i" ? "I" : String($0) }.joined(separator: " ")))
}
run("phrases", joins)

// Exercise one full library, short typed prefixes and common phrase contexts.
let dictionary =
  Array(vocabulary.prefix(250)) + [
    "Alderwick", "Everwell", "Summerside", "Bramblewood", "Fairbridge", "Foxhaven",
  ]
let protected = Set(dictionary.map { TypingLexicon.normalized($0) })
#if INDEXED
  let wordIndex = KeyboardPredictions.VocabularyIndex(dictionary)
#endif
var learned = LearnedVocabulary()
for word in vocabulary.prefix(115) {
  for _ in 0..<3 { learned.observe(["harbor", word]) }
}
let prompts = [
  "can you ", "have a ", "have a gr", "please let me ", "what time ", "alder", "your mo",
  "go home ", "great wo", "inside ", "please ca", "a", "the nex", "harbor ",
]
let typos = [
  "ssyill", "rrwally", "doubpe", "pplrase", "tommorow", "styill", "Ssyill", "wprkingg",
  "Whatelse", "goodmornign", "ovbiously", "messge", "adres", "defintely", "wrold", "pleaze",
  "letmeknow", "better", "vocabulary", "obvious", "wrld", "reducndancy", "teh", "friemd",
]
var sink = 0
@MainActor func measure(_ name: String, _ body: (Int) -> Int) {
  for i in 0..<50 { sink += body(i) }
  var timings: [Double] = []
  for i in 0..<1200 {
    let start = DispatchTime.now().uptimeNanoseconds
    sink += body(i)
    timings.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1000)
  }
  timings.sort()
  let median = timings[600]
  let p95 = timings[1140]
  print(String(format: "%@ median %.1f us p95 %.1f us", name, median, p95))
}
measure("correction") { i in
  let word = typos[i % typos.count]
  return TapCorrection.ranked(for: word, before: word, after: "", isKnownWord: known)?.words.count
    ?? 0
}
measure("prediction") { i in
  let text = prompts[i % prompts.count]
  let prefix = KeyboardPredictions.prefix(before: text, after: "") ?? ""
  let custom = learned.suggestions(before: text, prefix: prefix, phrases: true)
  if prefix.isEmpty {
    return KeyboardPredictions.nextWords(
      before: text, capitalized: false, locked: false,
      phrases: true, learned: custom
    ).count
  }
  #if DECODER
    let result = KeyboardPredictions.suggestionWords(
      for: prefix, before: text, capitalized: false,
      index: wordIndex, corrections: [], protected: protected,
      completions: { [] }, learned: custom, phrases: true)
  #elseif INDEX_ONLY
    let result = KeyboardPredictions.suggestionWords(
      for: prefix, before: text, capitalized: false,
      index: wordIndex, corrections: [], protected: protected,
      guesses: { [] }, completions: { [] }, learned: custom, phrases: true)
  #elseif INDEXED
    let result = KeyboardPredictions.suggestionWords(
      for: prefix, before: text, capitalized: false,
      vocabulary: dictionary, corrections: [], protected: protected,
      guesses: { [] }, completions: { [] }, learned: custom, phrases: true, index: wordIndex)
  #else
    let result = KeyboardPredictions.suggestionWords(
      for: prefix, before: text, capitalized: false,
      vocabulary: dictionary, corrections: [], protected: protected,
      guesses: { [] }, completions: { [] }, learned: custom, phrases: true)
  #endif
  return result.count
}
measure("learning") { i in
  return learned.observe(["harbor", vocabulary[i % 115]]) ? 1 : 0
}
print("checksum", sink)
