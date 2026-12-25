import AVFoundation
import Foundation
import Speech

/// Apple's English speech model on the iPhone itself, for when no service can be reached. Only the app downloads it, never
/// the keyboard. Its words are not sent out for cleanup.
public enum OfflineEnglish {
    static let model = "apple-offline"

    #if os(iOS)
    private static let english = Locale(identifier: "en-US")

    public static func installed() async -> Bool {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: english) else { return false }
        return await SpeechTranscriber.installedLocales.contains(locale)
    }

    public static func prepare() async throws {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: english) else {
            throw CocoaError(.featureUnsupported)
        }
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
        guard await installed() else { throw CocoaError(.featureUnsupported) }
    }

    static func transcribe(_ url: URL) async throws -> TranscriptionResult {
        let started = Date()
        guard await installed(),
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: english) else {
            throw CocoaError(.featureUnsupported)
        }
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [module])
        let reader = Task { () throws -> String in
            var parts = [String]()
            for try await result in module.results where result.isFinal {
                try Task.checkCancellation()
                parts.append(String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return parts.filter { !$0.isEmpty }.joined(separator: " ")
        }
        return try await withTaskCancellationHandler {
            do {
                let file = try AVAudioFile(forReading: url)
                try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
                let text = try await reader.value
                try Task.checkCancellation()
                guard !text.isEmpty else { throw CocoaError(.featureUnsupported) }
                return TranscriptionResult(text: text, model: model,
                                           durationMS: max(1, Int(Date().timeIntervalSince(started) * 1000)))
            } catch {
                reader.cancel()
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            reader.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
    #endif
}
