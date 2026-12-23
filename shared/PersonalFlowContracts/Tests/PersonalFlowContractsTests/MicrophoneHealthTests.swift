import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Microphone health signal analysis")
struct MicrophoneHealthTests {
    @Test func silenceIsQuietButNotADropout() throws {
        let report = try #require(MicrophoneHealth.analyze(Array(repeating: Float.zero, count: 16_000), sampleRate: 16_000))
        #expect(report.isTooQuiet)
        #expect(report.quietWindowCount == 4)
        #expect(!report.hasDropouts)
    }

    @Test func normalAndClippedInput() throws {
        let normal = try #require(MicrophoneHealth.analyze(Array(repeating: Float(0.12), count: 96_000), sampleRate: 16_000))
        #expect(!normal.isTooQuiet)
        #expect(!normal.hasDropouts)
        #expect(!normal.isClipping)
        #expect(normal.durationSeconds == 6)

        let clipped = try #require(MicrophoneHealth.analyze([Float(1), Float(-1)], sampleRate: 16_000))
        #expect(clipped.isClipping)
    }

    @Test func timestampGapIsDistinctFromQuietSamples() throws {
        var accumulator = MicrophoneHealth.Accumulator(sampleRate: 16_000)
        let voiced = Array(repeating: Float(0.12), count: 4_000)
        voiced.withUnsafeBufferPointer { accumulator.append($0, sampleTime: 0) }
        voiced.withUnsafeBufferPointer { accumulator.append($0, sampleTime: 8_000) }
        let report = try #require(accumulator.report)
        #expect(report.hasDropouts)
        #expect(!report.isTooQuiet)
        #expect(report.durationSeconds == 0.5)
    }

    @Test func chunkedAndSingleBufferSummariesMatch() throws {
        let samples = (0..<8_000).map { Float(sin(Double($0) * 0.04) * 0.2) }
        var chunked = MicrophoneHealth.Accumulator(sampleRate: 16_000)
        samples.withUnsafeBufferPointer { whole in
            chunked.append(UnsafeBufferPointer(rebasing: whole[..<3_000]), sampleTime: 0)
            chunked.append(UnsafeBufferPointer(rebasing: whole[3_000...]), sampleTime: 3_000)
        }
        let one = try #require(MicrophoneHealth.analyze(samples, sampleRate: 16_000))
        let many = try #require(chunked.report)
        #expect(abs(one.rms - many.rms) < 1e-12)
        #expect(one.peak == many.peak)
        #expect(one.quietWindowCount == many.quietWindowCount)
        #expect(one.durationSeconds == many.durationSeconds)
        #expect(one.hasDropouts == many.hasDropouts)
    }

    @Test func rejectsInvalidSamplesAndExtremeRates() {
        #expect(MicrophoneHealth.analyze([], sampleRate: 16_000) == nil)
        #expect(MicrophoneHealth.analyze([.nan], sampleRate: 16_000) == nil)
        #expect(MicrophoneHealth.analyze([0.1], sampleRate: 0) == nil)
        #expect(MicrophoneHealth.analyze([0.1], sampleRate: 1_000_000) == nil)
        var invalid = MicrophoneHealth.Accumulator(sampleRate: .infinity)
        [Float(0.1)].withUnsafeBufferPointer { invalid.append($0) }
        #expect(invalid.report == nil)
    }
}

private extension MicrophoneHealth {
    static func analyze(_ samples: [Float], sampleRate: Double) -> Report? {
        var accumulator = Accumulator(sampleRate: sampleRate)
        samples.withUnsafeBufferPointer { accumulator.append($0) }
        return accumulator.report
    }
}
