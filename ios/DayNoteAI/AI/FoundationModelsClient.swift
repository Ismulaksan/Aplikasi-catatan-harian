import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public struct OnDeviceModelStatus: Sendable, Equatable {
    public var isAvailable: Bool
    public var statusDescription: String
}

/// Wrapper around Apple's on-device FoundationModels framework (spec §23.1 & §23.3).
/// Transparently inspects hardware/OS eligibility and gracefully degrades to deterministic local processing
/// whenever Apple Intelligence is disabled, downloading, or unsupported.
public final class FoundationModelsClient: Sendable {
    public init() {}

    public func availabilityStatus() -> OnDeviceModelStatus {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return OnDeviceModelStatus(isAvailable: true, statusDescription: "Apple Foundation Models Ready (On-Device)")
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible:
                    return OnDeviceModelStatus(isAvailable: false, statusDescription: "Device not eligible for Apple Foundation Models")
                case .appleIntelligenceNotEnabled:
                    return OnDeviceModelStatus(isAvailable: false, statusDescription: "Apple Intelligence disabled in system settings")
                case .modelNotReady:
                    return OnDeviceModelStatus(isAvailable: false, statusDescription: "On-device model is downloading or preparing")
                @unknown default:
                    return OnDeviceModelStatus(isAvailable: false, statusDescription: "On-device model temporarily unavailable")
                }
            }
        }
        #endif
        return OnDeviceModelStatus(isAvailable: false, statusDescription: "Requires iOS 26+ with Apple Intelligence")
    }

    public func generateResponse(systemInstructions: String, userPrompt: String) async throws -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let session = LanguageModelSession(instructions: systemInstructions)
            let response = try await session.respond(to: userPrompt)
            let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        #endif
        return nil
    }
}
