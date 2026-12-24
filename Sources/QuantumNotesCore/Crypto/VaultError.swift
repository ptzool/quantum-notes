import Foundation

public enum VaultError: LocalizedError, Equatable {
    case invalidCredentials
    case corruptedData(String)
    case unsupportedVersion(Int)
    case weakPassword(String)
    case notFound
    case vaultAlreadyExists
    case invalidRecoveryKey
    case attachmentTooLarge
    case invalidBackup(String)
    case keychain(Int32)
    case biometryUnavailable
    case cancelled
    case enrollmentFailed(String)
    case invalidShares(String)
    case rotationBlocked(String)

    public var errorDescription: String? {
        switch self {
        case .invalidCredentials: "Hibás jelszó vagy kliens kulcs."
        case .corruptedData(let detail): "Sérült vagy hamisított adat: \(detail)"
        case .unsupportedVersion(let version): "Nem támogatott formátumverzió: \(version)"
        case .weakPassword(let reason): reason
        case .notFound: "Az elem nem található."
        case .vaultAlreadyExists: "Ebben a mappában már létezik széf."
        case .invalidRecoveryKey: "Érvénytelen helyreállítási kulcs."
        case .attachmentTooLarge: "A melléklet túl nagy (maximum 256 MB)."
        case .invalidBackup(let detail): "Érvénytelen mentés: \(detail)"
        case .keychain(let status): "Kulcstár hiba (\(status))."
        case .biometryUnavailable: "A Touch ID nem érhető el."
        case .cancelled: "Megszakítva."
        case .enrollmentFailed(let detail): "Eszköz-regisztráció sikertelen: \(detail)"
        case .invalidShares(let detail): "Érvénytelen kulcsrészek: \(detail)"
        case .rotationBlocked(let detail): "A kulcsforgatás nem indítható: \(detail)"
        }
    }
}
