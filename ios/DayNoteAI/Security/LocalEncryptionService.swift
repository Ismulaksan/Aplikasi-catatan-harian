import Foundation
import CryptoKit

public enum EncryptionError: Error, LocalizedError, Sendable {
    case sealedBoxCreationFailed
    case decryptionFailed

    public var errorDescription: String? {
        switch self {
        case .sealedBoxCreationFailed: return "Failed to encrypt sensitive payload."
        case .decryptionFailed: return "Failed to decrypt sensitive payload."
        }
    }
}

/// AES-256-GCM encryption for local sensitive files and encrypted data exports (spec §26).
/// Master symmetric key is generated once and persisted exclusively in Keychain Services.
public final class LocalEncryptionService: Sendable {
    private let keychain: KeychainService

    public init(keychain: KeychainService = KeychainService()) {
        self.keychain = keychain
    }

    public func encrypt(_ plaintext: Data) throws -> Data {
        let key = try loadOrCreateMasterKey()
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else { throw EncryptionError.sealedBoxCreationFailed }
        return combined
    }

    public func decrypt(_ ciphertext: Data) throws -> Data {
        let key = try loadOrCreateMasterKey()
        let box = try AES.GCM.SealedBox(combined: ciphertext)
        return try AES.GCM.open(box, using: key)
    }

    private func loadOrCreateMasterKey() throws -> SymmetricKey {
        if let existing = keychain.getData(for: .localEncryptionMasterKey), existing.count == 32 {
            return SymmetricKey(data: existing)
        }
        let newKey = SymmetricKey(size: .bits256)
        let raw = newKey.withUnsafeBytes { Data($0) }
        try keychain.setData(raw, for: .localEncryptionMasterKey)
        return newKey
    }
}
