import Foundation
import LocalAuthentication
import Security

public protocol SecretStore: Sendable {
    func save(_ data: Data, account: String, biometric: Bool) throws
    func load(account: String, biometric: Bool, prompt: String) async throws -> Data?
    func delete(account: String)
}

public enum SecretAccount {
    public static func clientKey(_ vaultID: UUID) -> String { "client-key.\(vaultID.uuidString)" }
    public static func pendingClientKey(_ vaultID: UUID) -> String { "client-key-next.\(vaultID.uuidString)" }
    public static func biometricMasterKey(_ vaultID: UUID) -> String { "bio-master.\(vaultID.uuidString)" }
    public static func deviceKey(_ vaultID: UUID) -> String { "device-kem.\(vaultID.uuidString)" }
}

/// Keychain-backed secrets, never synced to iCloud Keychain and bound to this device.
///
/// Biometric items use a Keychain access control (`.biometryCurrentSet`) when the app is
/// signed with a real developer identity. An ad-hoc signed build cannot use that
/// (errSecMissingEntitlement), so the item falls back to the regular device-only Keychain
/// guarded by a Touch ID prompt in the app. That fallback is weaker: it protects against
/// someone at an unlocked Mac, but not against code running as the same user.
public final class KeychainSecretStore: SecretStore {
    private static let service = "hu.quantumnotes.app"

    public init() {}

    public func save(_ data: Data, account: String, biometric: Bool) throws {
        delete(account: account)
        if biometric, saveWithBiometricAccessControl(data, account: account) { return }

        var query = baseQuery(account: account, dataProtection: false)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = biometric
            ? kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
    }

    public func load(account: String, biometric: Bool, prompt: String) async throws -> Data? {
        if biometric {
            let context = LAContext()
            context.localizedReason = prompt
            if let data = await read(account: account, dataProtection: true, context: context) { return data }
            guard itemExists(account: account) else { return nil }
            try await Self.authenticate(reason: prompt)
        }
        return await read(account: account, dataProtection: false, context: nil)
    }

    public func delete(account: String) {
        SecItemDelete(baseQuery(account: account, dataProtection: false) as CFDictionary)
        SecItemDelete(baseQuery(account: account, dataProtection: true) as CFDictionary)
    }

    public static func biometryAvailable() -> Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    // MARK: - Private

    private func saveWithBiometricAccessControl(_ data: Data, account: String) -> Bool {
        guard let control = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil
        ) else { return false }
        var query = baseQuery(account: account, dataProtection: true)
        query[kSecValueData as String] = data
        query[kSecAttrAccessControl as String] = control
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    private func itemExists(account: String) -> Bool {
        var query = baseQuery(account: account, dataProtection: false)
        query[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    private func read(account: String, dataProtection: Bool, context: LAContext?) async -> Data? {
        var query = baseQuery(account: account, dataProtection: dataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if let context { query[kSecUseAuthenticationContext as String] = context }
        let finalQuery = query
        return await Task.detached {
            var result: CFTypeRef?
            guard SecItemCopyMatching(finalQuery as CFDictionary, &result) == errSecSuccess else { return nil }
            return result as? Data
        }.value
    }

    private func baseQuery(account: String, dataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
        if dataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    private static func authenticate(reason: String) async throws {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            throw VaultError.biometryUnavailable
        }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) else {
                throw VaultError.cancelled
            }
        } catch let laError as LAError {
            switch laError.code {
            case .userCancel, .appCancel, .systemCancel: throw VaultError.cancelled
            default: throw VaultError.biometryUnavailable
            }
        }
    }
}
