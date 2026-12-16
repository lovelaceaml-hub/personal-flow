import Foundation

/// Bounded, pure signal checks shared by the Mac and iPhone microphone diagnostics.
/// Audio is summarized as it arrives and is never retained by this type.
public enum MicrophoneHealth {
    private static let minimumSampleRate = 8_000.0
    private static let maximumSampleRate = 192_000.0
    private static let clippingThreshold = 0.999
    private static let quietRMSFloor = 0.003
    private static let reportRMSFloor = 0.008
    private static let reportPeakFloor = 0.025

    public struct Report: Equatable, Sendable {
        public let durationSeconds: Double
        public let rms: Double
        public let peak: Double
        /// Natural quiet/silent windows. Advisory only, not evidence of a capture dropout.
        public let quietWindowCount: Int
        public let clippedSampleCount: Int
        /// True only when sample timestamps indicate missing or discontinuous frames.
        public let hasDropouts: Bool

        public var isClipping: Bool { clippedSampleCount > 0 }
        public var isTooQuiet: Bool {
            rms < MicrophoneHealth.reportRMSFloor || peak < MicrophoneHealth.reportPeakFloor
        }
    }

    /// Incremental accumulator. Memory use stays constant regardless of capture length.
    public struct Accumulator: Sendable {
        public let sampleRate: Double
        public private(set) var level = 0.0

        private var valid: Bool
        private var frameCount: Int64 = 0
        private var sumSquares = 0.0
        private var peak = 0.0
        private var clippedCount = 0
        private var quietWindowCount = 0
        private var windowSquares = 0.0
        private var windowFrames = 0
        private var hasDropouts = false
        private var nextSampleTime: Int64?
        private let windowSize: Int

        public init(sampleRate: Double) {
            self.sampleRate = sampleRate
            self.valid = sampleRate.isFinite
                && (MicrophoneHealth.minimumSampleRate...MicrophoneHealth.maximumSampleRate).contains(sampleRate)
            self.windowSize = sampleRate.isFinite && (MicrophoneHealth.minimumSampleRate...MicrophoneHealth.maximumSampleRate).contains(sampleRate)
                ? max(1, Int((sampleRate * 0.25).rounded())) : 1
        }

        /// Appends normalized mono Float PCM. Timestamps are sample-frame offsets within
        /// one capture. A forward jump or overlap marks a discontinuity. Omitting timestamps
        /// treats successive buffers as contiguous. Nonfinite input invalidates the report.
        public mutating func append(_ samples: UnsafeBufferPointer<Float>, sampleTime: Int64? = nil) {
            guard valid else { return }
            guard !samples.isEmpty else { return }

            if let sampleTime {
                guard sampleTime >= 0, Int64(samples.count) <= Int64.max - sampleTime else {
                    valid = false
                    return
                }
                if let expected = nextSampleTime, sampleTime != expected { hasDropouts = true }
                nextSampleTime = sampleTime + Int64(samples.count)
            } else if let expected = nextSampleTime {
                guard Int64(samples.count) <= Int64.max - expected else {
                    valid = false
                    return
                }
                nextSampleTime = expected + Int64(samples.count)
            }

            var chunkSquares = 0.0
            for sample in samples {
                let value = Double(sample)
                guard value.isFinite else { valid = false; return }
                let magnitude = abs(value)
                let square = value * value
                sumSquares += square
                chunkSquares += square
                peak = max(peak, magnitude)
                if magnitude >= MicrophoneHealth.clippingThreshold { clippedCount += 1 }
                windowSquares += square
                windowFrames += 1
                if windowFrames == windowSize {
                    if sqrt(windowSquares / Double(windowFrames)) < MicrophoneHealth.quietRMSFloor {
                        quietWindowCount += 1
                    }
                    windowSquares = 0
                    windowFrames = 0
                }
                frameCount += 1
            }
            level = sqrt(chunkSquares / Double(samples.count))
        }

        /// Snapshot of accumulated measurements. A trailing partial quiet window is counted.
        public var report: Report? {
            guard valid, frameCount > 0 else { return nil }
            let quietCount = quietWindowCount + (windowFrames > 0
                && sqrt(windowSquares / Double(windowFrames)) < MicrophoneHealth.quietRMSFloor ? 1 : 0)
            return Report(durationSeconds: Double(frameCount) / sampleRate,
                          rms: sqrt(sumSquares / Double(frameCount)), peak: peak,
                          quietWindowCount: quietCount, clippedSampleCount: clippedCount,
                          hasDropouts: hasDropouts)
        }
    }

    /// Convenience for tests and offline diagnostics. Production capture should feed an
    /// accumulator directly so raw samples need not be kept in memory.
    public static func analyze(_ samples: [Float], sampleRate: Double) -> Report? {
        var accumulator = Accumulator(sampleRate: sampleRate)
        samples.withUnsafeBufferPointer { accumulator.append($0) }
        return accumulator.report
    }
}
