import Foundation

/// One word as the live service heard it, with its place in the recording in seconds.
struct HeardWord: Equatable, Sendable {
    var text: String
    var start: Double
    var end: Double
}

/// Leaves out words that came from farther away than the person who dictates: a video, or somebody
/// across the room. It never changes the sound. It only decides which of the heard words to use.
///
/// Voices are told apart by loudness, and only while a voice or music keeps sounding when no word is heard,
/// as in a video. In a quiet room, or with only a fan or traffic, every word stays, so the person can speak
/// softly and somebody close by can join in. The person's own words matter more than a stray one, so every doubt keeps all of them:
/// - less than 12 dB between the loud and the soft words,
/// - a whisper, and loud words that are only knocks: neither has a pitch,
/// - a soft voice close by, which stops sharply where a distant one rings on in the room,
/// - fewer than four soft words, and one to three soft words beside the person's own.
/// Every few soft words must pass by themselves, so a video does not take the person's soft words with it.
struct NearVoice: Sendable {
    /// Mean square of every 10 ms.
    private var power: [Float] = []
    /// How clearly every 20 ms has a pitch, 0 to 1.
    private var pitch: [Float] = []
    /// How many 10 ms pieces had each level, from -100 dB up in whole dB. Gives the room's own noise.
    private var levels = [Int](repeating: 0, count: 101)
    private var pending: [Float] = []
    /// The sound at 4 kHz that still waits for its pitch.
    private var slow: [Float] = []

    private static let piece = 160

    // MARK: Sound

    /// 16 kHz mono PCM16, in order, exactly as it is sent.
    mutating func add(_ pcm: Data) {
        pcm.withUnsafeBytes { raw in
            // loadUnaligned: a slice of Data may start at an odd address.
            for offset in stride(from: 0, to: raw.count - 1, by: 2) {
                pending.append(Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: Int16.self))) / 32_768)
            }
        }
        var start = 0
        while pending.count - start >= Self.piece {
            var sum: Float = 0
            for group in stride(from: start, to: start + Self.piece, by: 4) {
                var four: Float = 0
                for index in group..<group + 4 {
                    sum += pending[index] * pending[index]
                    four += pending[index]
                }
                slow.append(four / 4)
            }
            power.append(sum / Float(Self.piece))
            levels[Int(min(0, max(-100, Self.decibels(power[power.count - 1]))) + 100)] += 1
            start += Self.piece
        }
        pending.removeFirst(start)
        // 40 ms for each 20 ms step.
        var from = 0
        while slow.count - from >= 160 {
            pitch.append(Self.pitch(slow[from..<from + 160]))
            from += 80
        }
        slow.removeFirst(from)
    }

    private static func decibels(_ power: Float) -> Double { 10 * log10(Double(power) + 1e-10) }

    /// The best match of the sound with itself, moved by one period of a voice of 80 to 400 Hz.
    private static func pitch(_ window: ArraySlice<Float>) -> Float {
        let mean = window.reduce(0, +) / Float(window.count)
        let x = window.map { $0 - mean }
        var best: Float = 0
        for lag in 10...50 {
            var both: Float = 0, first: Float = 0, second: Float = 0
            for index in 0..<x.count - lag {
                both += x[index] * x[index + lag]
                first += x[index] * x[index]
                second += x[index + lag] * x[index + lag]
            }
            let size = (first * second).squareRoot()
            if size > 0 { best = max(best, both / size) }
        }
        return best
    }

    /// The level over the 20 ms that end with this piece.
    private func level(at piece: Int) -> Double {
        Self.decibels((power[max(0, piece - 1)] + power[piece]) / 2)
    }

    /// Loudness and pitch of the loudest quarter of a word. Nil for a word outside the measured sound.
    private func measure(_ word: HeardWord) -> (level: Double, pitch: Double)? {
        let first = Int(word.start * 50)
        let last = min(max(first + 1, Int((word.end * 50).rounded(.up))), power.count / 2, pitch.count)
        guard first >= 0, first < last else { return nil }
        let steps = (first..<last).map { (level: level(at: $0 * 2 + 1), pitch: Double(pitch[$0])) }
            .sorted { $0.level > $1.level }.prefix(max(1, (last - first + 3) / 4))
        let count = Double(steps.count)
        return (steps.reduce(0) { $0 + $1.level } / count, steps.reduce(0) { $0 + $1.pitch } / count)
    }

    /// The steepest fall within 50 ms, in dB.
    private func fall(_ word: HeardWord) -> Double? {
        let first = Int(word.start * 100), last = min(Int(word.end * 100) + 12, power.count)
        guard first >= 0, last - first >= 12 else { return nil }
        let heard = (first..<last).map(level(at:))
        return (0..<heard.count - 5).map { heard[$0] - heard[$0 + 5] }.max()
    }

    /// How sharply these words stop. A few say too little about the room. Of more, the steepest quarter
    /// counts, because most words run into the next one.
    private func steepness(_ words: some Sequence<HeardWord>) -> Double? {
        let falls = words.compactMap(fall)
        guard falls.count >= 4 else { return nil }
        let sorted = falls.sorted(), place = Double(falls.count - 1) * 0.75, index = Int(place)
        return sorted[index] + (sorted[min(index + 1, falls.count - 1)] - sorted[index]) * (place - Double(index))
    }

    /// The level that only 3 in 100 pieces stay under: the room without voices. Without the pieces of
    /// complete silence, which come from the device and not from the room.
    private var noise: Double {
        var left = levels.dropFirst().reduce(0, +) * 3 / 100
        for (index, count) in levels.enumerated().dropFirst() {
            left -= count
            if left < 0 { return Double(index - 100) }
        }
        return 0
    }

    /// Whether a voice or music plays on in the background: there is hardly any rest between the words, and what
    /// is heard there has a pitch, unlike traffic, a fan or breath. `soft` is the level of the soft words, and
    /// `seconds` how long they last. A video that talks without a rest leaves nothing between its words to
    /// measure. It is known by filling two of the person's pauses, which one long soft passage does not.
    private func goesOn(_ words: [HeardWord], isFar: [Bool], soft: Double, seconds: Double) -> Bool {
        let middle = pow(10, (noise + soft) / 20)
        var quiet = 0.0, loud = 0.0, sung = 0.0
        for (word, following) in zip(words, words.dropFirst()) {
            // A word still rings for a moment, and the next one can start a little early.
            let from = Int(word.end * 100) + 25, to = min(Int(following.start * 100) - 5, power.count - 2)
            guard from < to else { continue }
            for piece in from..<to {
                let sound = power[piece - 2...piece + 2].reduce(0, +) / 5
                if Double(sound) < middle {
                    quiet += 0.01
                } else {
                    loud += 0.01
                    if piece / 2 < pitch.count { sung += Double(pitch[piece / 2]) * 0.01 }
                }
            }
        }
        let all = seconds + quiet + loud
        if loud >= 0.15, sung >= 0.5 * loud, quiet < 0.2 * all { return true }
        var pauses = 0, run = 0
        for far in isFar {
            run = far ? run + 1 : 0
            if run == 4 { pauses += 1 }
        }
        return pauses >= 2 && seconds >= 6 && loud < 0.5 && quiet < 0.1 * all
    }

    // MARK: Words

    /// Which words to use, one answer for each. All of them unless a distant voice is clear.
    func keeps(_ words: [HeardWord]) -> [Bool] {
        let all = [Bool](repeating: true, count: words.count)
        var sound: [(level: Double, pitch: Double)] = []
        for (index, word) in words.enumerated() {
            guard (0..<1e6).contains(word.start), (0..<1e6).contains(word.end) else { return all }
            // The service can place the first word of a sentence up to half a second too early, over silence.
            var whole = word
            if index + 1 < words.count { whole.end = max(word.end, min(word.end + 0.5, words[index + 1].start)) }
            guard let measured = measure(whole) else { return all }
            sound.append(measured)
        }
        let seconds = words.map { min(1, max(0.08, $0.end - $0.start)) }
        func mean(_ value: KeyPath<(level: Double, pitch: Double), Double>, _ indices: some Collection<Int>) -> Double {
            indices.reduce(0) { $0 + sound[$1][keyPath: value] * seconds[$1] } / indices.reduce(0) { $0 + seconds[$1] }
        }

        guard let groups = Self.groups(levels: sound.map(\.level), seconds: seconds) else { return all }
        let gap = groups.loud - groups.soft
        let isFar = sound.map { $0.level < groups.soft + gap / 2 }
        let near = words.indices.filter { !isFar[$0] }, far = words.indices.filter { isFar[$0] }
        // Noise hides the end of a fall, so words that are only a little louder than the room need less.
        // The larger the step in loudness, the less the echo has to show, up to a step of 20 dB.
        let share = 0.62 + 0.03 * min(6, max(0, gap - 14))
        let sharp = min(10, share * (groups.soft - noise))
        guard gap >= 12, near.reduce(0, { $0 + seconds[$1] }) >= 1, mean(\.pitch, near) >= 0.5,
              goesOn(words, isFar: isFar, soft: groups.soft, seconds: far.reduce(0) { $0 + seconds[$1] }),
              let steepness = steepness(far.map { words[$0] }), steepness < sharp else { return all }

        var keeps = isFar.map { !$0 }
        var next = 0
        while next < words.count {
            guard isFar[next] else { next += 1; continue }
            let first = next
            repeat { next += 1 } while next < words.count && isFar[next] && words[next].start - words[next - 1].end <= 0.6
            let stretch = first..<next
            // One to three soft words beside the person's own are theirs, such as "to the" or a fading end.
            let follows = first > 0 && !isFar[first - 1] && words[first].start - words[first - 1].end <= 0.5
            let leads = next < words.count && !isFar[next] && words[next].start - words[next - 1].end <= 0.5
            let belongs = stretch.count <= (follows && leads ? 3 : follows || leads ? 2 : 0)
            let isSharp = self.steepness(words[stretch]).map { $0 > sharp } ?? false
            if belongs || isSharp {
                for index in stretch { keeps[index] = true }
            }
            // A video can run straight into a soft or whispered sentence of the person, so look at every four words.
            for start in first...max(first, next - 4) {
                let four = start..<min(start + 4, next)
                if mean(\.level, four) > groups.soft + 0.12 * gap || mean(\.pitch, four) < 0.5 {
                    for index in four { keeps[index] = true }
                }
            }
        }
        return keeps
    }

    /// Splits the levels where the two halves are each most alike.
    private static func groups(
        levels: [Double], seconds: [Double]
    ) -> (soft: Double, loud: Double)? {
        let order = levels.indices.sorted { levels[$0] < levels[$1] }
        let total = seconds.reduce(0, +)
        let sum = levels.indices.reduce(0) { $0 + levels[$1] * seconds[$1] }
        var softSeconds = 0.0, softSum = 0.0, best = -Double.infinity
        var result: (Double, Double)?
        for index in order.dropLast() {
            softSeconds += seconds[index]
            softSum += levels[index] * seconds[index]
            let loudSeconds = total - softSeconds
            let soft = softSum / softSeconds, loud = (sum - softSum) / loudSeconds
            let between = softSeconds * loudSeconds * (loud - soft) * (loud - soft)
            if between > best {
                best = between
                result = (soft, loud)
            }
        }
        return result
    }
}
