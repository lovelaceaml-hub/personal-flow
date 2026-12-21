import Foundation

// Release-mode benchmark of the Swift engines. This executable lives beside
// its temporary resource copies. No phone, system checker or personal data.
extension Bundle { static var module: Bundle { .main } }

let known: (String) -> Bool = { TypingLexicon.frequency($0) != nil }
let vocabulary = Array(
  TypingLexicon.bundledWords.lazy.map { $0.0 }.filter {
    $0.count >= 6 && $0.count <= 12 && $0.utf8.allSatisfy { $0 >= 97 && $0 <= 122 }
  }.prefix(250))
@MainActor func run(_ kind: String, _ mutations: [(String, String)]) {
  var success = 0
  var optional = 0
  var uncertain = 0
  var wrong: [(String, String, String)] = []
  for (s, expected) in mutations {
    let b = TapCorrection.ranked(for: s, before: s, after: nil, isKnownWord: known)
    if b?.confident == true, let r = b?.words.first {
      if r == expected { success += 1 } else { wrong.append((s, expected, r)) }
    } else if b?.words.contains(expected) == true {
      optional += 1
    } else {
      uncertain += 1
    }
  }
  print(
    kind, mutations.count, success, optional, uncertain, wrong.count, "mismatches", wrong.prefix(4))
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
  #if INDEXED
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
