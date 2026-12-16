#if os(iOS)
import AVFoundation
import Foundation
import Speech

/// Asset downloads must be initiated in the containing app. Never download
/// from the keyboard or send an offline result back through cloud polish.
public enum FamilyOffline {
    private static let english = Locale(identifier: "en-US")

    public static func installed() async -> Bool {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: english) else { return false }
        return await SpeechTranscriber.installedLocales.contains(locale)
    }

    public static func prepare() async throws {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: english) else {
            throw FamilyConnection.PairError.unavailable
        }
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
        guard await installed() else { throw FamilyConnection.PairError.unavailable }
    }

    static func transcribe(_ url: URL) async throws -> TranscriptionResult {
        let started = Date()
        guard await installed(),
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: english) else {
            throw FamilyConnection.PairError.unavailable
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
                guard !text.isEmpty else { throw FamilyConnection.PairError.unavailable }
                return TranscriptionResult(text: text, model: "apple-offline",
                                           durationMS: max(1,Int(Date().timeIntervalSince(started) * 1000)))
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
}
#endif
