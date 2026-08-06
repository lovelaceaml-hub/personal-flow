#if os(iOS)
import AVFoundation
import Foundation
import Speech

/// The fallback for when the Mac cannot be reached.
///
/// It is a fallback and it says so: on-device transcription has no vocabulary pass, no
/// snippets and no polish, so anything it produces is marked **unpolished** and the
/// recording stays in the spool so the Mac can redo it properly later. That is the honest
/// shape — text now, and the good version once the Mac is back — rather than pretending
/// the two paths are equivalent.
///
/// Assets are re-checked every time. `AssetInventory` can reclaim a downloaded model when
/// the phone is short of space, so "it worked last week" is not evidence it will work now
/// (PLAN.md: *"re-check at runtime — the system can reclaim assets"*).
public actor OfflineTranscriber {

    public enum OfflineError: Error, LocalizedError {
        case unavailable(String)
        case assetsMissing
        case noSpeechFound

        public var errorDescription: String? {
            switch self {
            case .unavailable(let detail): return "On-device transcription is not available. \(detail)"
            case .assetsMissing: return "The on-device speech model is not installed yet."
            case .noSpeechFound: return "Nothing could be made out in that recording."
            }
        }

        /// docs/CONTRACTS.md error taxonomy.
        public var code: String {
            switch self {
            case .unavailable, .assetsMissing: return "model_missing"
            case .noSpeechFound: return "asr_failure"
            }
        }
    }

    public struct Availability: Sendable, Equatable {
        public let isSupported: Bool
        public let assetsInstalled: Bool
        public let detail: String

        public var isReady: Bool { isSupported && assetsInstalled }
    }

    private let locale = Locale(identifier: "en-US")

    public init() {}

    // MARK: - Availability

    /// Never downloads. Asking is cheap; downloading is a decision that belongs to Anthony.
    public func availability() async -> Availability {
        guard SpeechTranscriber.isAvailable else {
            return Availability(isSupported: false, assetsInstalled: false,
                                detail: "This iPhone does not support on-device transcription.")
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        do {
            let needsInstall = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) != nil
            return Availability(
                isSupported: true,
                assetsInstalled: !needsInstall,
                detail: needsInstall ? "The English speech model still needs downloading." : "Ready."
            )
        } catch {
            return Availability(isSupported: true, assetsInstalled: false,
                                detail: "Could not check the speech model: \(error.localizedDescription)")
        }
    }

    /// Downloads the English model, on an explicit press only. Progress is reported so a
    /// several-hundred-megabyte download is never a frozen screen.
    public func installAssets(progress: @Sendable @escaping (Double) -> Void) async throws {
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
            progress(1)
            return                       // already installed
        }
        let observation = request.progress.observe(\.fractionCompleted, options: [.initial, .new]) { p, _ in
            progress(p.fractionCompleted)
        }
        defer { observation.invalidate() }
        try await request.downloadAndInstall()
        progress(1)
    }

    // MARK: - Transcription

    /// Transcribes a finished recording. The file is the 16 kHz mono WAV the recorder
    /// wrote, which is also exactly what was going to be uploaded — so the offline path and
    /// the Mac path always see identical audio, and a later re-send cannot disagree with
    /// what he already read on screen.
    public func transcribe(fileURL: URL) async throws -> String {
        guard SpeechTranscriber.isAvailable else {
            throw OfflineError.unavailable("SpeechTranscriber reports unavailable.")
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        // Re-checked here, not cached: the system can reclaim the assets between uses.
        if (try? await AssetInventory.assetInstallationRequest(supporting: [transcriber])) != nil {
            throw OfflineError.assetsMissing
        }

        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: fileURL)
        } catch {
            throw OfflineError.unavailable("The recording could not be opened: \(error.localizedDescription)")
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        // The results stream has to be consumed while the analysis runs; collecting it
        // afterwards would deadlock waiting on a sequence that has already finished.
        let collector = Task { () -> String in
            var pieces: [String] = []
            for try await result in transcriber.results {
                pieces.append(String(result.text.characters))
            }
            return pieces.joined()
        }

        do {
            _ = try await analyzer.analyzeSequence(from: file)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            collector.cancel()
            throw OfflineError.unavailable(error.localizedDescription)
        }

        let text = try await collector.value
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw OfflineError.noSpeechFound }
        return trimmed
    }
}
#endif
