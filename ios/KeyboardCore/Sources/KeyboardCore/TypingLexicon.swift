import Foundation

/// Shared offline English frequencies for taps and swipes. Call prepare off the main thread to warm the index.
enum TypingLexicon {
    // Preserve the original swipe entries and their ordering.
    static let bundledWords: [(String, Double)] = {
        guard let url = Bundle.module.url(forResource: "english-swipe-lexicon", withExtension: "tsv"),
              let data = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return data.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t")
            guard parts.count == 2, let frequency = Double(parts[1]) else { return nil }
            return (String(parts[0]), frequency)
        }
    }()

    /// Everyday words missing from the bundled sample, chosen and reviewed by hand.
    /// Taps and swipes share one weight, high enough to correct toward. Not part
    /// of the wordfreq data.
    static let everydayWords: [(String, Double)] = """
        redundancy misspelled typo typos dimmer swiped swiping keyboards emoji emojis dictation
        dictating correcting autocorrect reminders shortcut shortcuts screenshots voicemail
        voicemails passcode passcodes usernames login logins logout signup unsubscribe unsubscribed
        resend resending restarting restarted router routers hotspot earbuds laptops touchscreen
        browsers inbox outbox uploads uploading attachments clipboard livestream livestreaming
        webinar webinars podcasts playlists hashtags selfies texted
        iMessage MacBook AirTags AirDrop AirPods FaceTime facetimed facetiming Venmo Zelle cashback
        Costco Instacart DoorDash Lyft Hulu TikTok Airbnb Kleenex Tupperware Ziploc
        babysit babysitter babysitting carpool carpooling carpooled daycare preschool playdate
        playdates sleepover toddlers diaper diapers stroller strollers pacifier onesie carseat potty
        crayons legos slime trampoline scooters skateboard recess lunchbox backpacks naps napping
        naptime snooze snoozed oversleep overslept
        grandma's grandpa's auntie nephews nieces stepmom stepdad fiance fiancee bridesmaid
        bridesmaids groomsmen birthdays cookout potluck pumpkins snowman ornaments valentines
        hangout hangouts meetup
        copay deductible dosage pharmacist prescriptions refill refills refilled antibiotic
        ibuprofen migraine migraines nauseous dizzy congested sinus vaccinated bandage bandages
        checkup checkups orthodontist pediatrician dermatologist optometrist chiropractor paramedic
        paramedics ultrasound telehealth caregiver caregivers outpatient inpatient hospice biopsy
        invoice invoices invoiced invoicing spreadsheet spreadsheets timesheet timesheets reimburse
        reimbursed reimbursement reimbursements refunds refunded deadlines workflow workflows
        onboarding offboarding coworker coworkers freelancer brainstorm brainstorming deliverables
        lanyard stapler photocopy laminate laminated notarized notary realtor
        reschedule rescheduled rescheduling postpone canceling cancelling commuting layover
        itinerary itineraries suitcase suitcases rideshare crosswalk pothole potholes
        errand errands plumber electrician handyman roofer locksmith thermostat faucet plunger leaky
        doorbell flashlight mailbox patio dryer detergent hamper vacuuming vacuumed mop mopping
        declutter tidy tidying unpack unpacked unpacking repack rinse roommates waive waived frayed
        brunch leftovers leftover takeout appetizer appetizers entree lasagna ramen tacos burrito
        burritos quesadilla nachos guacamole salsa tortilla tortillas chipotle sriracha teriyaki
        dumplings meatballs meatloaf casserole marinade shellfish tofu hummus quinoa edamame avocado
        avocados broccoli cauliflower zucchini cilantro veggie veggies pickle pickles ketchup
        oatmeal granola pancake waffle waffles bagel bagels croissant croissants muffin muffins
        cupcake cupcakes brownie brownies popsicle popsicles smoothie smoothies espresso cappuccino
        latte lattes barista creamer decaf matcha boba kombucha margarita margaritas vegans keto
        carbs
        reheat reheated reheating preheat simmer defrost thaw thawed microwaved skillet spatula
        workouts treadmill cardio pilates dumbbell dumbbells jogging jogged hiked sneakers sandals
        leggings hoodie hoodies flannel sweatshirt sweatshirts sweatpants pajamas swimsuit swimsuits
        boardwalk
        sunscreen toothpaste toothbrush mouthwash deodorant conditioner moisturizer mascara eyeliner
        eyebrow manicure pedicure haircuts
        pups kittens leash vets veterinarian hamster raccoon squirrels mosquitoes succulent
        succulents sprinkler sprinklers
        humid chilly breezy drizzle drizzling thunderstorm thunderstorms
        embarrass gotcha whoops hooray hangry grumpy cranky sorta playtime lunchtime dinnertime
        """.split(whereSeparator: \.isWhitespace).map { (String($0), 4.6) }

    private struct Index: Sendable {
        let frequencies: [String: Double]
        let words: [String]
        let tree: [Int]
        let base: Int
        let ends: WordEnds

        init() {
            var frequencies: [String: Double] = [:]
            for (word, frequency) in TypingLexicon.bundledWords + TypingLexicon.everydayWords {
                let key = TypingLexicon.normalized(word)
                frequencies[key] = max(frequencies[key] ?? -.infinity, frequency)
            }
            self.frequencies = frequencies
            self.ends = WordEnds(frequencies.keys)
            let words = frequencies.keys.sorted()
            self.words = words
            var base = 1
            while base < words.count { base *= 2 }
            self.base = base
            // Range maximum tree stores word indices, with lexical ties.
            var tree = Array(repeating: -1, count: base * 2)
            for i in words.indices { tree[base + i] = i }
            if base > 1 {
                for i in stride(from: base - 1, through: 1, by: -1) {
                    tree[i] = Self.better(tree[i * 2], tree[i * 2 + 1], words, frequencies)
                }
            }
            self.tree = tree
        }

        func better(_ a: Int, _ b: Int) -> Int {
            Self.better(a, b, words, frequencies)
        }

        private static func better(_ a: Int, _ b: Int, _ words: [String], _ frequencies: [String: Double]) -> Int {
            if a < 0 { return b }
            if b < 0 { return a }
            let af = frequencies[words[a]] ?? 0
            let bf = frequencies[words[b]] ?? 0
            return af == bf ? min(a, b) : (af > bf ? a : b)
        }

        func lowerBound(_ word: String) -> Int {
            var lo = 0, hi = words.count
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                if words[mid] < word { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }

        func best(_ range: Range<Int>) -> Int {
            var lo = range.lowerBound + base, hi = range.upperBound + base
            var result = -1
            while lo < hi {
                if lo & 1 == 1 { result = better(result, tree[lo]); lo += 1 }
                if hi & 1 == 1 { hi -= 1; result = better(result, tree[hi]) }
                lo /= 2
                hi /= 2
            }
            return result
        }
    }

    /// Check a word's first and last three letters before allocating a String.
    /// Two bits per three-letter combination, independent of lexicon size.
    private struct WordEnds: Sendable {
        private var flags = [UInt8](repeating: 0, count: 26 * 26 * 26)

        init(_ words: Dictionary<String, Double>.Keys) {
            for word in words {
                let bytes = Array(word.utf8)
                guard bytes.count >= 6, bytes.allSatisfy({ (97...122).contains($0) }) else { continue }
                flags[key(bytes, 0)] |= 1
                flags[key(bytes, bytes.count - 3)] |= 2
            }
        }

        private func key(_ letters: [UInt8], _ i: Int) -> Int {
            (Int(letters[i] - 97) * 26 + Int(letters[i+1] - 97)) * 26 + Int(letters[i+2] - 97)
        }

        /// Only called for a lowercase ASCII letter buffer of length six or more.
        func allows(_ letters: [UInt8]) -> Bool {
            flags[key(letters, 0)] & 1 != 0 && flags[key(letters, letters.count - 3)] & 2 != 0
        }
    }

    private static let index = Index()

    static func normalized(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    static func prepare() {
        _ = index
        _ = Spelling.shared
    }

    /// Zipf frequency, or nil for words outside the local dictionary.
    static func frequency(_ word: String) -> Double? {
        index.frequencies[normalized(word)]
    }

    /// Avoid repeated Unicode normalization in the bounded ASCII split search.
    static func letterFrequency(_ lowercase: String) -> Double? {
        index.frequencies[lowercase]
    }

    /// All dictionary words one insertion, deletion, substitution or adjacent swap away.
    static func nearby(_ word: String) -> [String] {
        let word = normalized(word)
        let bytes = Array(word.utf8)
        guard !bytes.isEmpty, bytes.count <= 64,
              bytes.allSatisfy({ (97...122).contains($0) || $0 == 39 }) else { return [] }
        let frequencies = index.frequencies
        let alphabet = Array(UInt8(97)...UInt8(122)) + [39]
        var result = Set<String>()
        var edit = bytes
        func record() {
            let candidate = String(decoding: edit, as: UTF8.self)
            if candidate != word, frequencies[candidate] != nil { result.insert(candidate) }
        }
        // Reuse one buffer for deletions, substitutions, transpositions and
        // insertions. Restore it after each edit so candidates stay independent.
        edit.reserveCapacity(bytes.count + 1)
        for i in bytes.indices {
            edit.remove(at: i)
            record()
            edit.insert(bytes[i], at: i)
            for letter in alphabet where letter != bytes[i] {
                edit[i] = letter
                record()
            }
            edit[i] = bytes[i]
            if i + 1 < bytes.count, bytes[i] != bytes[i + 1] {
                edit.swapAt(i, i + 1)
                record()
                edit.swapAt(i, i + 1)
            }
        }
        for i in 0...bytes.count {
            for letter in alphabet {
                edit.insert(letter, at: i)
                record()
                edit.remove(at: i)
            }
        }
        return result.sorted()
    }

    /// Search two independent, physical typing slips without expanding every
    /// possible pair of alphabet edits or building a second dictionary index.
    static func combinedSlips(_ source: String, neighbors: [UInt8: [UInt8]]) -> Set<String> {
        let bytes = Array(source.utf8)
        guard (6...14).contains(bytes.count), bytes.allSatisfy({ (97...122).contains($0) }) else { return [] }
        var found = Set<String>()
        let lookup = index
        var edit = bytes
        // After a repeated tap, the remaining mistake may also be a missed
        // letter, an extra letter or an adjacent swap.
        for i in 1..<bytes.count where bytes[i] == bytes[i - 1] {
            if i >= 2, bytes[i] == bytes[i - 2] { continue }
            edit.remove(at: i)
            found.formUnion(nearby(String(decoding: edit, as: UTF8.self)))
            edit.insert(bytes[i], at: i)
        }
        // For equal lengths, enumerate only adjacent keys and swapped pairs.
        // Each path is visited once, in increasing order of the edited positions.
        func explore(from start: Int, remaining: Int) {
            if remaining == 0 {
                guard lookup.ends.allows(edit) else { return }
                let word = String(decoding: edit, as: UTF8.self)
                if lookup.frequencies[word] != nil { found.insert(word) }
                return
            }
            for i in start..<bytes.count {
                for key in neighbors[bytes[i], default: []] {
                    edit[i] = key
                    explore(from: i + 1, remaining: remaining - 1)
                }
                edit[i] = bytes[i]
                if i + 1 < bytes.count, bytes[i] != bytes[i + 1] {
                    edit.swapAt(i, i + 1)
                    explore(from: i + 2, remaining: remaining - 1)
                    edit.swapAt(i, i + 1)
                }
            }
        }
        explore(from: 0, remaining: 2)
        return found
    }

    /// Highest-frequency prefix matches, using a range index without scanning the prefix.
    static func completions(_ prefix: String, limit: Int) -> [String] {
        let prefix = normalized(prefix)
        guard prefix.utf8.count <= 64, limit > 0,
              prefix.utf8.allSatisfy({ (97...122).contains($0) || $0 == 39 }) else { return [] }
        let index = self.index
        let lo = prefix.isEmpty ? 0 : index.lowerBound(prefix)
        let hi = prefix.isEmpty ? index.words.count : index.lowerBound(prefix + "{")
        guard lo < hi else { return [] }
        var ranges = [lo..<hi]
        var result: [String] = []
        while result.count < min(limit, hi - lo) {
            var best = -1
            var selected = 0
            for (i, range) in ranges.enumerated() {
                let candidate = index.best(range)
                if index.better(candidate, best) == candidate {
                    best = candidate
                    selected = i
                }
            }
            guard best >= 0 else { break }
            result.append(index.words[best])
            let range = ranges.remove(at: selected)
            if range.lowerBound < best { ranges.append(range.lowerBound..<best) }
            if best + 1 < range.upperBound { ranges.append((best + 1)..<range.upperBound) }
        }
        return result
    }
}
