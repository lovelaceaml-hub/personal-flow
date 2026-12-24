import Foundation
import UIKit
// Reads words, prints 1 when Apple's checker accepts the word as typed or with a capital, else 0.
let checker = UITextChecker()
func known(_ w: String) -> Bool {
  checker.rangeOfMisspelledWord(in: w, range: NSRange(location: 0, length: w.utf16.count), startingAt: 0, wrap: false, language: "en_US").location == NSNotFound
}
let words = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\n").map(String.init)
print(words.map { "\($0)\t\(known($0) ? 1 : 0)\t\(known($0.prefix(1).uppercased() + $0.dropFirst()) ? 1 : 0)" }.joined(separator: "\n"))
