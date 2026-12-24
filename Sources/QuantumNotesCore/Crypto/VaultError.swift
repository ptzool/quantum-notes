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
    case invalidImport(String)
    /// Seconds to wait before the next password attempt.
    case tooManyAttempts(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidCredentials: L10n.tr("Hibás jelszó vagy kliens kulcs.")
        case .corruptedData(let detail): L10n.tr("Sérült vagy hamisított adat: %@", L10n.tr(detail))
        case .unsupportedVersion(let version): L10n.tr("Nem támogatott formátumverzió: %lld", version)
        case .weakPassword(let reason): L10n.tr(reason)
        case .notFound: L10n.tr("Az elem nem található.")
        case .vaultAlreadyExists: L10n.tr("Ebben a mappában már létezik széf.")
        case .invalidRecoveryKey: L10n.tr("Érvénytelen helyreállítási kulcs.")
        case .attachmentTooLarge: L10n.tr("A melléklet túl nagy (maximum 256 MB).")
        case .invalidBackup(let detail): L10n.tr("Érvénytelen mentés: %@", L10n.tr(detail))
        case .keychain(let status): L10n.tr("Kulcstár hiba (%lld).", Int(status))
        case .biometryUnavailable: L10n.tr("A Touch ID nem érhető el.")
        case .cancelled: L10n.tr("Megszakítva.")
        case .enrollmentFailed(let detail): L10n.tr("Eszköz-regisztráció sikertelen: %@", detail)
        case .invalidShares(let detail): L10n.tr("Érvénytelen kulcsrészek: %@", L10n.tr(detail))
        case .rotationBlocked(let detail): L10n.tr("A kulcsforgatás nem indítható: %@", L10n.tr(detail))
        case .invalidImport(let detail): L10n.tr("Az importálás nem sikerült: %@", L10n.tr(detail))
        case .tooManyAttempts(let seconds): L10n.tr("Túl sok sikertelen próbálkozás. Próbáld újra %lld másodperc múlva.", seconds)
        }
    }
}
