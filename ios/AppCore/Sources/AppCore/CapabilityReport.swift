#if os(iOS)
import Foundation
import PersonalFlowContracts
import Speech
import UIKit

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Phase 0B gate: "SpeechTranscriber/Foundation Models capability log".
///
/// This exists to record what this specific iPhone can actually do, so Phase 3's offline
/// fallback is designed against measured facts rather than assumptions. It never asks for
/// a download and never blocks — it only reports.
public struct CapabilityReport: Codable, Sendable {
    public struct Device: Codable, Sendable {
        public let systemName: String
        public let systemVersion: String
        public let model: String
        public let identifier: String   // e.g. "iPhone17,1"
        public let processorCount: Int
        public let physicalMemoryBytes: UInt64

        enum CodingKeys: String, CodingKey {
            case systemName = "system_name"
            case systemVersion = "system_version"
            case model
            case identifier
            case processorCount = "processor_count"
            case physicalMemoryBytes = "physical_memory_bytes"
        }
    }

    public struct SpeechCapability: Codable, Sendable {
        public let isAvailable: Bool
        public let supportedLocaleCount: Int
        public let installedLocaleCount: Int
        public let englishSupported: Bool
        public let englishInstalled: Bool
        /// `unsupported` | `supported` | `downloading` | `installed` | `unknown`
        public let assetStatus: String
        /// True when an installation request exists — i.e. assets are NOT already installed.
        public let installationRequired: Bool
        public let note: String?

        enum CodingKeys: String, CodingKey {
            case isAvailable = "is_available"
            case supportedLocaleCount = "supported_locale_count"
            case installedLocaleCount = "installed_locale_count"
            case englishSupported = "english_supported"
            case englishInstalled = "english_installed"
            case assetStatus = "asset_status"
            case installationRequired = "installation_required"
            case note
        }
    }

    public struct FoundationModelsCapability: Codable, Sendable {
        public let frameworkPresent: Bool
        /// `available` | `device_not_eligible` | `apple_intelligence_not_enabled` | `model_not_ready` | `unavailable_other` | `absent`
        public let availability: String

        enum CodingKeys: String, CodingKey {
            case frameworkPresent = "framework_present"
            case availability
        }
    }

    public let generatedAt: Date
    public let device: Device
    public let appGroup: AppGroup.Probe
    public let memory: MemoryProbe
    public let speech: SpeechCapability
    public let foundationModels: FoundationModelsCapability

    enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at"
        case device
        case appGroup = "app_group"
        case memory
        case speech
        case foundationModels = "foundation_models"
    }

    public static func collect() async -> CapabilityReport {
        CapabilityReport(
            generatedAt: Date(),
            device: await currentDevice(),
            appGroup: AppGroup.probe(),
            memory: .current(),
            speech: await speechCapability(),
            foundationModels: foundationModelsCapability()
        )
    }

    @MainActor
    private static func currentDevice() -> Device {
        var systemInfo = utsname()
        uname(&systemInfo)
        let identifier = withUnsafeBytes(of: &systemInfo.machine) { raw in
            String(cString: raw.baseAddress!.assumingMemoryBound(to: CChar.self))
        }
        let device = UIDevice.current
        return Device(
            systemName: device.systemName,
            systemVersion: device.systemVersion,
            model: device.model,
            identifier: identifier,
            processorCount: ProcessInfo.processInfo.processorCount,
            physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory
        )
    }

    private static func speechCapability() async -> SpeechCapability {
        let english = Locale(identifier: "en-US")
        let supported = await SpeechTranscriber.supportedLocales
        let installed = await SpeechTranscriber.installedLocales

        // Locale identifiers vary in separator and region ("en_US" vs "en-US"), so compare
        // on language code — matching raw identifiers here would silently under-report.
        func containsEnglish(_ locales: [Locale]) -> Bool {
            locales.contains { $0.language.languageCode?.identifier == "en" }
        }

        let transcriber = SpeechTranscriber(locale: english, preset: .progressiveTranscription)
        let status = await AssetInventory.status(forModules: [transcriber])
        var installationRequired = false
        var note: String?
        do {
            // A non-nil request means assets are missing. We deliberately do NOT call
            // downloadAndInstall() — Phase 3 asks Anthony first, at onboarding.
            installationRequired = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) != nil
        } catch {
            note = "assetInstallationRequest threw: \(error)"
        }

        return SpeechCapability(
            isAvailable: SpeechTranscriber.isAvailable,
            supportedLocaleCount: supported.count,
            installedLocaleCount: installed.count,
            englishSupported: containsEnglish(supported),
            englishInstalled: containsEnglish(installed),
            assetStatus: String(describing: status),
            installationRequired: installationRequired,
            note: note
        )
    }

    private static func foundationModelsCapability() -> FoundationModelsCapability {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available:
            return FoundationModelsCapability(frameworkPresent: true, availability: "available")
        case .unavailable(let reason):
            let text: String
            switch reason {
            case .deviceNotEligible: text = "device_not_eligible"
            case .appleIntelligenceNotEnabled: text = "apple_intelligence_not_enabled"
            case .modelNotReady: text = "model_not_ready"
            @unknown default: text = "unavailable_other"
            }
            return FoundationModelsCapability(frameworkPresent: true, availability: text)
        }
        #else
        return FoundationModelsCapability(frameworkPresent: false, availability: "absent")
        #endif
    }

    public func jsonText() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self), let text = String(data: data, encoding: .utf8) else {
            return "{\"error\":\"capability report failed to encode\"}"
        }
        return text
    }
}
#endif
