import AppKit
import CryptoKit
import Foundation
import QuantumNotesCore
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

enum SidebarSelection: Hashable {
    case all
    case unfiled
    case tasks
    case trash
    case folder(UUID)
    case tag(String)
}

@MainActor
final class AppState: ObservableObject {
    enum Phase { case setup, locked, needsClientKey, unlocked }

    @Published var phase: Phase = .setup
    @Published var notes: [UUID: Note] = [:] {
        didSet { contentVersion &+= 1 }
    }
    @Published var folders: [UUID: Folder] = [:] {
        didSet { contentVersion &+= 1 }
    }
    @Published var selection: SidebarSelection = .all
    @Published var selectedNoteID: UUID?
    @Published var searchText = ""
    @Published var errorMessage: String?
    @Published var infoMessage: String?
    @Published var isBusy = false
    @Published var recoveryKeyToShow: String?
    @Published var sharesToShow: [String]?
    @Published var biometricEnabled = false
    @Published var pendingDevices: [DeviceRecord] = []
    @Published var enrollmentFingerprint: String?
    @Published var unreadableCount = 0
    @Published var integrityIssues: [IntegrityIssue] = []
    /// Password KDF of the open vault, for the security settings.
    @Published var kdfDescription = ""
    @Published var kdfOutdated = false
    /// True when FileVault is off on the startup disk; the warning can be hidden until next launch.
    @Published var fileVaultOff = false
    @Published var fileVaultWarningHidden = false
    @Published var vaultURL: URL
    @Published private(set) var backStack: [UUID] = []
    @Published var collapsedFolders: Set<UUID> = []

    @Published var sortKey: NoteSortKey {
        didSet {
            UserDefaults.standard.set(sortKey.rawValue, forKey: Keys.sortKey)
            if oldValue != sortKey { sortAscending = sortKey.defaultAscending }
        }
    }

    @Published var sortAscending: Bool {
        didSet { UserDefaults.standard.set(sortAscending, forKey: Keys.sortAscending) }
    }

    @Published var autoBackupEnabled: Bool {
        didSet { UserDefaults.standard.set(autoBackupEnabled, forKey: Keys.autoBackupEnabled) }
    }

    @Published var autoBackupPath: String? {
        didSet { UserDefaults.standard.set(autoBackupPath, forKey: Keys.autoBackupPath) }
    }

    @Published var autoBackupIntervalMinutes: Int {
        didSet { UserDefaults.standard.set(autoBackupIntervalMinutes, forKey: Keys.autoBackupInterval) }
    }

    @Published var autoBackupKeep: Int {
        didSet { UserDefaults.standard.set(autoBackupKeep, forKey: Keys.autoBackupKeep) }
    }

    @Published private(set) var lastBackupDate: Date?
    @Published private(set) var lastBackupError: String?
    @Published private(set) var isBackingUp = false

    /// "system" or one of `L10n.supportedLanguages`. Takes effect after the next launch.
    @Published var language: String {
        didSet {
            UserDefaults.standard.set(language, forKey: Keys.language)
            if language == "system" {
                UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            } else {
                UserDefaults.standard.set([language], forKey: "AppleLanguages")
            }
        }
    }

    /// Days a note stays in the trash before it is deleted for good; 0 keeps it until emptied.
    @Published var trashRetentionDays: Int {
        didSet { UserDefaults.standard.set(trashRetentionDays, forKey: Keys.trashRetentionDays) }
    }

    @Published var showGraph = false
    @Published var showHistory: Bool {
        didSet { UserDefaults.standard.set(showHistory, forKey: Keys.showHistory) }
    }

    @Published var recordHistory: Bool {
        didSet {
            UserDefaults.standard.set(recordHistory, forKey: Keys.recordHistory)
            vault?.recordsHistory = recordHistory
        }
    }

    @Published var autoLockMinutes: Int {
        didSet { UserDefaults.standard.set(autoLockMinutes, forKey: Keys.autoLockMinutes) }
    }

    private enum Keys {
        static let vaultPath = "vaultPath"
        static let autoLockMinutes = "autoLockMinutes"
        static let showHistory = "showHistory"
        static let trashRetentionDays = "trashRetentionDays"
        static let language = "appLanguage"
        static let autoBackupEnabled = "autoBackupEnabled"
        static let autoBackupPath = "autoBackupPath"
        static let autoBackupInterval = "autoBackupIntervalMinutes"
        static let autoBackupKeep = "autoBackupKeep"
        static let lastBackup = "lastAutoBackup"
        static let backedUpSequence = "lastBackedUpSequence"
        static let sortKey = "noteSortKey"
        static let sortAscending = "noteSortAscending"
        static let recordHistory = "recordHistory"
        static func biometric(_ id: UUID) -> String { "biometric.\(id.uuidString)" }
    }

    private let secrets: SecretStore = KeychainSecretStore()
    private var vault: Vault?
    private var header: VaultHeader?
    private var index = SearchIndex()
    /// Links between live notes, updated per note so resolving and backlinks stay O(1).
    private var linkIndex = NoteLinkIndex()
    /// Bumped on every change to `notes` or `folders`; derived values are cached per version.
    private var contentVersion = 0
    private let derived = DerivedCache()
    private var visibleCache: (key: String, notes: [Note])?
    /// History diffs, kept across note switches. Memory only, cleared on lock.
    let deltaCache = DeltaCache()
    private var pendingSaves: [UUID: Task<Void, Never>] = [:]
    private var backgroundTasks: [Task<Void, Never>] = []
    private var activityMonitor: Any?
    private var lastActivity = Date()
    /// Decoded inline images, in memory only. Cleared on lock.
    private let imageCache = NSCache<NSUUID, NSImage>()
    private var backedUpSequence: UInt64?
    private var lastBackupAttempt: Date?

    static let defaultVaultURL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("QuantumNotes/Vault")

    init() {
        let stored = UserDefaults.standard.string(forKey: Keys.vaultPath)
        vaultURL = stored.map { URL(fileURLWithPath: $0) } ?? Self.defaultVaultURL
        let minutes = UserDefaults.standard.integer(forKey: Keys.autoLockMinutes)
        autoLockMinutes = minutes == 0 ? 5 : minutes
        let storedKey = UserDefaults.standard.string(forKey: Keys.sortKey).flatMap(NoteSortKey.init(rawValue:)) ?? .modified
        sortKey = storedKey
        sortAscending = UserDefaults.standard.object(forKey: Keys.sortAscending) as? Bool ?? storedKey.defaultAscending
        autoBackupEnabled = UserDefaults.standard.bool(forKey: Keys.autoBackupEnabled)
        autoBackupPath = UserDefaults.standard.string(forKey: Keys.autoBackupPath)
        let interval = UserDefaults.standard.integer(forKey: Keys.autoBackupInterval)
        autoBackupIntervalMinutes = interval == 0 ? 60 : interval
        let keep = UserDefaults.standard.integer(forKey: Keys.autoBackupKeep)
        autoBackupKeep = keep == 0 ? 10 : keep
        lastBackupDate = UserDefaults.standard.object(forKey: Keys.lastBackup) as? Date
        backedUpSequence = UserDefaults.standard.object(forKey: Keys.backedUpSequence) as? UInt64
        language = UserDefaults.standard.string(forKey: Keys.language) ?? "system"
        showHistory = UserDefaults.standard.bool(forKey: Keys.showHistory)
        trashRetentionDays = UserDefaults.standard.object(forKey: Keys.trashRetentionDays) as? Int ?? 30
        recordHistory = UserDefaults.standard.object(forKey: Keys.recordHistory) as? Bool ?? true
        observeSystemEvents()
    }

    // MARK: - Bootstrap and lifecycle

    func bootstrap() async {
        checkFileVault()
        guard Vault.exists(at: vaultURL), let header = try? Vault.readHeader(at: vaultURL) else {
            phase = .setup
            return
        }
        self.header = header
        biometricEnabled = UserDefaults.standard.bool(forKey: Keys.biometric(header.vaultID))
        var storedKey = try? await secrets.load(account: SecretAccount.clientKey(header.vaultID), biometric: false, prompt: "")
        let hasClientKey = storedKey != nil
        storedKey?.wipe()
        if hasClientKey {
            phase = .locked
        } else {
            phase = .needsClientKey
            await resumeEnrollmentIfPending()
        }
    }

    func chooseVaultFolder(_ url: URL) async {
        vaultURL = url
        UserDefaults.standard.set(url.path, forKey: Keys.vaultPath)
        await bootstrap()
    }

    func lock() {
        imageCache.removeAllObjects()
        ClipboardGuard.clearIfOwned()
        flushPendingSaves()
        if let vault, autoBackupEnabled, hasUnbackedChanges(vault) { startAutoBackup(vault) }
        stopBackgroundWork()
        vault = nil
        notes = [:]
        folders = [:]
        index = SearchIndex()
        linkIndex = NoteLinkIndex()
        perNoteCache = PerNoteCache()
        derived.clear()
        visibleCache = nil
        deltaCache.clear()
        selectedNoteID = nil
        searchText = ""
        pendingDevices = []
        integrityIssues = []
        guard phase == .unlocked else { return }
        phase = .locked
    }

    // MARK: - Create / unlock

    func createVault(password: String, confirmation: String) async {
        guard password == confirmation else { return fail(VaultError.weakPassword(L10n.tr("A két jelszó nem egyezik."))) }
        let url = vaultURL
        await perform {
            let (vault, clientKey) = try await Task.detached { try Vault.create(at: url, password: password, stateDirectory: Vault.defaultStateDirectory) }.value
            try self.secrets.save(
                clientKey.withUnsafeBytes { Data($0) },
                account: SecretAccount.clientKey(vault.header.vaultID),
                biometric: false
            )
            self.recoveryKeyToShow = RecoveryKey.encode(clientKey)
            self.header = vault.header
            self.attach(vault)
        }
    }

    func unlock(password: String) async {
        guard let header else { return }
        let url = vaultURL
        await perform {
            guard var data = try await self.secrets.load(account: SecretAccount.clientKey(header.vaultID), biometric: false, prompt: "") else {
                self.phase = .needsClientKey
                return
            }
            let clientKey = SymmetricKey(data: data)
            data.wipe()
            let vault: Vault
            do {
                vault = try await Task.detached { try Vault.unlock(at: url, password: password, clientKey: clientKey, stateDirectory: Vault.defaultStateDirectory) }.value
            } catch VaultError.invalidCredentials {
                vault = try await self.unlockWithPendingClientKey(password: password, header: header, url: url)
            }
            self.attach(vault)
        }
    }

    /// A client key rotation that was interrupted between the header write and the Keychain update
    /// leaves the new key under a pending account. Use it if the stored key no longer fits.
    private func unlockWithPendingClientKey(password: String, header: VaultHeader, url: URL) async throws -> Vault {
        let pendingAccount = SecretAccount.pendingClientKey(header.vaultID)
        guard var data = try await secrets.load(account: pendingAccount, biometric: false, prompt: "") else {
            throw VaultError.invalidCredentials
        }
        let pendingKey = SymmetricKey(data: data)
        let vault = try await Task.detached { try Vault.unlock(at: url, password: password, clientKey: pendingKey, stateDirectory: Vault.defaultStateDirectory) }.value
        try secrets.save(data, account: SecretAccount.clientKey(header.vaultID), biometric: false)
        secrets.delete(account: pendingAccount)
        data.wipe()
        return vault
    }

    func unlockWithBiometrics() async {
        guard let header, biometricEnabled else { return }
        let url = vaultURL
        await perform {
            guard var data = try await self.secrets.load(
                account: SecretAccount.biometricMasterKey(header.vaultID), biometric: true, prompt: L10n.tr("Jegyzetek feloldása")
            ) else { throw VaultError.biometryUnavailable }
            let masterKey = SymmetricKey(data: data)
            data.wipe()
            let vault = try await Task.detached { try Vault.unlock(at: url, masterKey: masterKey, stateDirectory: Vault.defaultStateDirectory) }.value
            self.attach(vault)
        }
    }

    func setBiometricEnabled(_ enabled: Bool) {
        guard let vault else { return }
        let id = vault.header.vaultID
        do {
            if enabled {
                guard KeychainSecretStore.biometryAvailable() else { throw VaultError.biometryUnavailable }
                var masterBytes = vault.masterKeyBytes()
                defer { masterBytes.wipe() }
                try secrets.save(masterBytes, account: SecretAccount.biometricMasterKey(id), biometric: true)
            } else {
                secrets.delete(account: SecretAccount.biometricMasterKey(id))
            }
            UserDefaults.standard.set(enabled, forKey: Keys.biometric(id))
            biometricEnabled = enabled
        } catch {
            fail(error)
        }
    }

    private func attach(_ vault: Vault) {
        vault.recordsHistory = recordHistory
        kdfDescription = vault.header.kdf.displayName
        kdfOutdated = vault.header.kdf.isOutdated
        self.vault = vault
        header = vault.header
        biometricEnabled = UserDefaults.standard.bool(forKey: Keys.biometric(vault.header.vaultID))
        refreshFromVault()
        purgeExpiredTrash()
        phase = .unlocked
        startBackgroundWork()
    }

    // MARK: - Client key and device enrollment

    func submitRecoveryKey(_ text: String) async {
        guard let header else { return }
        await perform {
            let key = try RecoveryKey.decodeAny(text)
            var bytes = key.withUnsafeBytes { Data($0) }
            defer { bytes.wipe() }
            try self.secrets.save(bytes, account: SecretAccount.clientKey(header.vaultID), biometric: false)
            self.phase = .locked
        }
    }

    func requestEnrollment() async {
        guard let header else { return }
        await perform {
            let name = Host.current().localizedName ?? "Mac"
            let (record, material) = try DeviceEnrollment.createRequest(deviceName: name)
            try self.secrets.save(try JSONEncoder().encode(material), account: SecretAccount.deviceKey(header.vaultID), biometric: false)
            try Vault.writeDeviceRecord(record, to: self.vaultURL)
            self.enrollmentFingerprint = record.fingerprint
            self.startEnrollmentPolling(material: material, vaultID: header.vaultID)
        }
    }

    private func resumeEnrollmentIfPending() async {
        guard let header,
              let data = try? await secrets.load(account: SecretAccount.deviceKey(header.vaultID), biometric: false, prompt: ""),
              let material = try? JSONDecoder().decode(DeviceKeyMaterial.self, from: data),
              let record = Vault.readDeviceRecord(id: material.id, at: vaultURL)
        else { return }
        enrollmentFingerprint = record.fingerprint
        startEnrollmentPolling(material: material, vaultID: header.vaultID)
    }

    private func startEnrollmentPolling(material: DeviceKeyMaterial, vaultID: UUID) {
        backgroundTasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, self.phase == .needsClientKey else { return }
                guard let grant = Vault.readDeviceRecord(id: material.id, at: self.vaultURL)?.grant else { continue }
                do {
                    let clientKey = try DeviceEnrollment.openGrant(grant, material: material, vaultID: vaultID)
                    var bytes = clientKey.withUnsafeBytes { Data($0) }
                    defer { bytes.wipe() }
                    try self.secrets.save(bytes, account: SecretAccount.clientKey(vaultID), biometric: false)
                    self.secrets.delete(account: SecretAccount.deviceKey(vaultID))
                    try? FileManager.default.removeItem(
                        at: self.vaultURL.appendingPathComponent("devices/\(material.id.uuidString).json")
                    )
                    self.enrollmentFingerprint = nil
                    self.phase = .locked
                } catch {
                    self.fail(error)
                }
                return
            }
        })
    }

    func approve(_ device: DeviceRecord) async {
        guard let vault else { return }
        await perform {
            guard var data = try await self.secrets.load(account: SecretAccount.clientKey(vault.header.vaultID), biometric: false, prompt: "") else {
                throw VaultError.invalidCredentials
            }
            let clientKey = SymmetricKey(data: data)
            data.wipe()
            try vault.approve(device: device, clientKey: clientKey)
            self.pendingDevices = vault.pendingDevices()
            self.infoMessage = L10n.tr("%@ jóváhagyva. Az új eszközön add meg a jelszót.", device.name)
        }
    }

    func revealRecoveryKey(password: String) async {
        guard let vault else { return }
        await perform {
            guard var data = try await self.secrets.load(account: SecretAccount.clientKey(vault.header.vaultID), biometric: false, prompt: "") else {
                throw VaultError.invalidCredentials
            }
            let clientKey = SymmetricKey(data: data)
            data.wipe()
            try await Task.detached { try vault.verifyCredentials(password: password, clientKey: clientKey) }.value
            self.recoveryKeyToShow = RecoveryKey.encode(clientKey)
        }
    }

    func changePassword(current: String, new: String) async {
        guard let vault else { return }
        await perform {
            guard var data = try await self.secrets.load(account: SecretAccount.clientKey(vault.header.vaultID), biometric: false, prompt: "") else {
                throw VaultError.invalidCredentials
            }
            let clientKey = SymmetricKey(data: data)
            data.wipe()
            try await Task.detached { try vault.changePassword(current: current, new: new, clientKey: clientKey) }.value
            self.header = vault.header
            self.kdfDescription = vault.header.kdf.displayName
            self.kdfOutdated = vault.header.kdf.isOutdated
            self.infoMessage = L10n.tr("A jelszó megváltozott.")
        }
    }

    /// Moves an older vault's password slot to Argon2id without changing the password.
    func upgradeKDF(password: String) async {
        guard let vault else { return }
        await perform {
            var data = try await self.loadClientKeyData(vault)
            let clientKey = SymmetricKey(data: data)
            data.wipe()
            try await Task.detached { try vault.upgradeKDF(password: password, clientKey: clientKey) }.value
            self.header = vault.header
            self.kdfDescription = vault.header.kdf.displayName
            self.kdfOutdated = vault.header.kdf.isOutdated
            self.infoMessage = L10n.tr("A jelszó-kulcsszármaztatás frissítve: %@", vault.header.kdf.displayName)
        }
    }

    // MARK: - Key rotation and recovery shares

    /// Re-encrypts the whole vault under a new master key. Other devices must unlock once with
    /// their password afterwards, and the Touch ID item is refreshed here.
    func rotateMasterKey(password: String) async {
        guard let vault else { return }
        flushPendingSaves()
        await perform {
            var data = try await self.loadClientKeyData(vault)
            let clientKey = SymmetricKey(data: data)
            data.wipe()
            try await Task.detached { try vault.rotateMasterKey(password: password, clientKey: clientKey) }.value
            if self.biometricEnabled {
                var master = vault.masterKeyBytes()
                defer { master.wipe() }
                try self.secrets.save(master, account: SecretAccount.biometricMasterKey(vault.header.vaultID), biometric: true)
            }
            self.refreshFromVault()
            self.infoMessage = L10n.tr("A fő kulcs lecserélődött, minden fájl újra lett titkosítva. A többi eszközön egyszer jelszóval kell feloldani.")
        }
    }

    /// Replaces the client key, shows the new recovery key, and revokes paired devices.
    func rotateClientKey(password: String) async {
        guard let vault else { return }
        let id = vault.header.vaultID
        await perform {
            var data = try await self.loadClientKeyData(vault)
            let current = SymmetricKey(data: data)
            data.wipe()
            let next = SymmetricKey(size: .bits256)
            var nextBytes = next.withUnsafeBytes { Data($0) }
            defer { nextBytes.wipe() }
            try self.secrets.save(nextBytes, account: SecretAccount.pendingClientKey(id), biometric: false)
            do {
                try await Task.detached { try vault.rotateClientKey(password: password, currentClientKey: current, newClientKey: next) }.value
            } catch {
                self.secrets.delete(account: SecretAccount.pendingClientKey(id))
                throw error
            }
            try self.secrets.save(nextBytes, account: SecretAccount.clientKey(id), biometric: false)
            self.secrets.delete(account: SecretAccount.pendingClientKey(id))
            self.pendingDevices = vault.pendingDevices()
            self.recoveryKeyToShow = RecoveryKey.encode(next)
        }
    }

    /// Splits the recovery key into Shamir shares; any `threshold` of them restore it.
    func splitRecoveryKey(password: String, threshold: Int, count: Int) async {
        guard let vault else { return }
        await perform {
            var data = try await self.loadClientKeyData(vault)
            let clientKey = SymmetricKey(data: data)
            try await Task.detached { try vault.verifyCredentials(password: password, clientKey: clientKey) }.value
            defer { data.wipe() }
            self.sharesToShow = try SecretSharing.split(data, threshold: threshold, count: count)
        }
    }

    private func loadClientKeyData(_ vault: Vault) async throws -> Data {
        guard let data = try await secrets.load(account: SecretAccount.clientKey(vault.header.vaultID), biometric: false, prompt: "") else {
            throw VaultError.invalidCredentials
        }
        return data
    }

    // MARK: - Automatic backup

    var autoBackupURL: URL? { autoBackupPath.map { URL(fileURLWithPath: $0) } }

    /// Rejects folders inside the vault, which would put backups into the synced vault folder.
    func chooseAutoBackupFolder(_ url: URL) {
        guard !AutoBackup.isInside(url, of: vaultURL) else {
            errorMessage = L10n.tr("A mentési mappa nem lehet a széf mappájában.")
            return
        }
        autoBackupPath = url.path
        lastBackupError = nil
    }

    func backupNow() {
        guard let vault else { return }
        flushPendingSaves()
        startAutoBackup(vault)
    }

    private func hasUnbackedChanges(_ vault: Vault) -> Bool {
        backedUpSequence != vault.changeSequence
    }

    private func autoBackupIfDue() {
        guard autoBackupEnabled, autoBackupURL != nil, !isBackingUp, let vault, hasUnbackedChanges(vault) else { return }
        let interval = TimeInterval(autoBackupIntervalMinutes * 60)
        let dueSinceSuccess = Date().timeIntervalSince(lastBackupDate ?? .distantPast) >= interval
        // After a failure, wait a few minutes instead of retrying every tick.
        let retryOK = Date().timeIntervalSince(lastBackupAttempt ?? .distantPast) >= min(interval, 300)
        guard dueSinceSuccess, retryOK else { return }
        flushPendingSaves()
        startAutoBackup(vault)
    }

    private func startAutoBackup(_ vault: Vault) {
        guard let directory = autoBackupURL, !isBackingUp else {
            if autoBackupURL == nil { errorMessage = L10n.tr("Előbb válassz mentési mappát.") }
            return
        }
        isBackingUp = true
        lastBackupAttempt = Date()
        let keep = autoBackupKeep
        let sequence = vault.changeSequence
        Task {
            do {
                _ = try await Task.detached { try AutoBackup.run(vault: vault, to: directory, keep: keep) }.value
                lastBackupDate = Date()
                UserDefaults.standard.set(lastBackupDate, forKey: Keys.lastBackup)
                backedUpSequence = sequence
                UserDefaults.standard.set(sequence, forKey: Keys.backedUpSequence)
                lastBackupError = nil
            } catch {
                lastBackupError = error.localizedDescription
            }
            isBackingUp = false
        }
    }

    // MARK: - Backup

    func exportBackup(to url: URL) async {
        guard let vault else { return }
        flushPendingSaves()
        await perform {
            try await Task.detached { try BackupArchive.export(vault: vault, to: url) }.value
            self.infoMessage = L10n.tr("Mentés elkészült: %@", url.lastPathComponent)
        }
    }

    /// Restores a backup after checking that it comes from the vault these credentials open
    /// (see `BackupArchive.restore`), then opens it. `recoveryKey` may be empty when this Mac
    /// still has the vault's client key in the Keychain.
    func restoreBackup(from archive: URL, into directory: URL, password: String, recoveryKey: String) async {
        var restored = false
        await perform {
            let info = try await Task.detached { try BackupArchive.inspect(archive) }.value
            let account = SecretAccount.clientKey(info.vaultID)
            let clientKey: SymmetricKey
            if !recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                clientKey = try RecoveryKey.decodeAny(recoveryKey)
            } else if var data = try await self.secrets.load(account: account, biometric: false, prompt: "") {
                clientKey = SymmetricKey(data: data)
                data.wipe()
            } else {
                throw VaultError.invalidRecoveryKey
            }
            let result = try await Task.detached {
                try BackupArchive.restore(
                    from: archive, to: directory, password: password, clientKey: clientKey,
                    stateDirectory: Vault.defaultStateDirectory
                )
            }.value
            var bytes = clientKey.withUnsafeBytes { Data($0) }
            defer { bytes.wipe() }
            try self.secrets.save(bytes, account: account, biometric: false)
            self.infoMessage = L10n.tr("%lld fájl visszaállítva, a mentés eredete ellenőrizve.", result.fileCount)
            await self.chooseVaultFolder(directory)
            restored = true
        }
        if restored { await unlock(password: password) }
    }

    // MARK: - FileVault

    private func checkFileVault() {
        Task {
            let status = await Task.detached { DiskEncryption.fileVaultStatus() }.value
            fileVaultOff = status == .off
        }
    }

    func openFileVaultSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?FileVault",
            "x-apple.systempreferences:com.apple.preference.security?FileVault",
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) { return }
        }
    }

    // MARK: - Import

    /// Asks for a Joplin JEX file or RAW export folder and imports it into a new folder.
    func chooseJoplinImport() {
        guard phase == .unlocked else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "jex") ?? .data, .folder]
        panel.message = L10n.tr("Válaszd ki a Joplin JEX exportot (.jex) vagy a RAW export mappáját.")
        panel.prompt = L10n.tr("Importálás")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await importJoplin(from: url) }
    }

    func importJoplin(from url: URL) async {
        guard let vault else { return }
        flushPendingSaves()
        let rootName = L10n.tr("Joplin import (%@)", Date().formatted(.dateTime.year().month().day().hour().minute()))
        await perform {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let summary = try await Task.detached {
                try JoplinImporter.run(from: url, into: vault, rootFolderName: rootName)
            }.value
            self.refreshFromVault()
            if let root = summary.rootFolderID { self.selection = .folder(root) }
            self.infoMessage = Self.describe(summary, rootName: rootName)
        }
    }

    private static func describe(_ summary: JoplinImportSummary, rootName: String) -> String {
        var lines = [L10n.tr("Joplin import kész: %lld jegyzet, %lld mappa, %lld melléklet a(z) „%@” mappába.",
                             summary.notes, summary.folders, summary.attachments, rootName)]
        if summary.skippedEncrypted + summary.skippedDeletedOrConflict + summary.skippedAttachments > 0 {
            lines.append(L10n.tr("Kihagyva: %lld titkosított elem, %lld törölt vagy ütköző jegyzet, %lld hiányzó vagy túl nagy melléklet.",
                                 summary.skippedEncrypted, summary.skippedDeletedOrConflict, summary.skippedAttachments))
        }
        lines.append(L10n.tr("Az export titkosítatlan, importálás után érdemes törölni."))
        return lines.joined(separator: "\n\n")
    }

    // MARK: - Notes

    @discardableResult
    func createNote(title: String = "", folderID: UUID? = nil, template: NoteTemplate? = nil) -> UUID? {
        guard let vault else { return nil }
        var note = Note(title: title, folderID: folderID)
        if selection == .trash || selection == .tasks { selection = .all }
        if folderID == nil, case .folder(let id) = selection { note.folderID = id }
        if case .tag(let tag) = selection { note.tags = [tag] }
        if let template {
            note.body = TemplateEngine.expand(template.body, title: title)
            for tag in template.tags where !note.tags.contains(tag) { note.tags.append(tag) }
        }
        do {
            try vault.save(note)
            store(note)
            selectedNoteID = note.id
            return note.id
        } catch {
            fail(error)
            return nil
        }
    }

    // MARK: - Typing

    /// Text typed into the editor that is not yet in `notes`. Kept outside `@Published` state, so a
    /// keystroke does not re-render the sidebar, the note list and every other view observing the app.
    private var draft: (id: UUID, body: String)?
    private var draftCommit: Task<Void, Never>?

    /// The body as the editor should show it: the draft if there is one.
    func editorBody(of id: UUID) -> String {
        if let draft, draft.id == id { return draft.body }
        return notes[id]?.body ?? ""
    }

    /// Called by the editor on every keystroke; the rest of the app sees the text after a short pause.
    func editBody(_ id: UUID, _ body: String) {
        if let draft, draft.id != id { commitDraft() }
        draft = (id, body)
        draftCommit?.cancel()
        draftCommit = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.commitDraft()
        }
    }

    func commitDraft() {
        draftCommit?.cancel()
        draftCommit = nil
        guard let pending = draft else { return }
        draft = nil
        if notes[pending.id]?.body != pending.body { updateNote(pending.id) { $0.body = pending.body } }
    }

    func updateNote(_ id: UUID, _ mutate: (inout Note) -> Void) {
        guard var note = notes[id] else { return }
        // Any other change to the note starts from what is in the editor, so no keystroke is lost.
        if let pending = draft, pending.id == id {
            draftCommit?.cancel()
            draftCommit = nil
            draft = nil
            note.body = pending.body
        }
        mutate(&note)
        note.modifiedAt = Date()
        store(note)
        pendingSaves[id]?.cancel()
        pendingSaves[id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.persist(id)
        }
    }

    /// Moves `dragged` to the position of `target` in the list currently shown and keeps that order.
    /// Works from any sort order: the visible order is frozen as the manual order first.
    func reorderNote(_ dragged: UUID, to target: UUID) {
        guard dragged != target, searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var ids = visibleNotes.map(\.id)
        guard let from = ids.firstIndex(of: dragged), let to = ids.firstIndex(of: target) else { return }
        let wasManual = sortKey == .manual
        let before = Dictionary(uniqueKeysWithValues: ids.map { ($0, notes[$0]?.manualOrder) })
        ids.remove(at: from)
        ids.insert(dragged, at: to)
        let updates = ManualOrder.updates(
            ordered: ids.map { (id: $0, order: before[$0] ?? nil) }, moved: dragged, trustExisting: wasManual
        )
        for (id, order) in updates { setManualOrder(order, for: id) }
        if !wasManual { sortKey = .manual }
    }

    /// Stores a position without touching the modification time or the history.
    private func setManualOrder(_ order: Double, for id: UUID) {
        guard var note = notes[id] else { return }
        note.manualOrder = order
        notes[id] = note
        pendingSaves[id]?.cancel()
        persist(id)
    }

    // MARK: - Trash

    /// Notes that are not in the trash.
    var liveNotes: [Note] {
        derived.value("live", version: contentVersion) { notes.values.filter { !$0.isTrashed } }
    }

    var trashCount: Int {
        derived.value("trashCount", version: contentVersion) { notes.values.count(where: \.isTrashed) }
    }

    /// Title keys of live notes, for colouring `[[links]]` that resolve.
    var linkKeys: Set<String> { linkIndex.knownKeys }

    /// Current title of the note an id link points at.
    func titleOfLinkedNote(_ target: String) -> String? { linkIndex.resolve(target).flatMap { notes[$0]?.title } }

    func isKnownLinkTarget(_ target: String) -> Bool { linkIndex.resolve(target) != nil }

    /// The single place that changes a note in memory, so every index stays in step.
    private func store(_ note: Note) {
        notes[note.id] = note
        index.upsert(note)
        linkIndex.upsert(note)
    }

    private func forget(_ id: UUID) {
        notes[id] = nil
        index.remove(id)
        linkIndex.remove(id)
        perNoteCache.forget(id)
    }

    /// Moves the note to the trash. It can be restored until it is deleted permanently or expires.
    func moveToTrash(_ id: UUID) {
        guard let vault, notes[id] != nil else { return }
        flushPendingSave(id)
        do {
            store(try vault.moveToTrash(id))
            if selectedNoteID == id, selection != .trash { selectedNoteID = nil }
        } catch {
            fail(error)
        }
    }

    func restoreFromTrash(_ id: UUID) {
        guard let vault else { return }
        do {
            store(try vault.restoreFromTrash(id))
            folders = vault.folders // restoring a note may bring back its trashed folders
            if selectedNoteID == id { selectedNoteID = nil }
        } catch {
            fail(error)
        }
    }

    /// Deletes the note and its attachments for good.
    func deleteNotePermanently(_ id: UUID) {
        if draft?.id == id {
            draftCommit?.cancel()
            draft = nil
        }
        pendingSaves[id]?.cancel()
        pendingSaves[id] = nil
        do {
            try vault?.deleteNote(id)
            forget(id)
            if selectedNoteID == id { selectedNoteID = nil }
        } catch {
            fail(error)
        }
    }

    func emptyTrash() {
        guard let vault else { return }
        do {
            try vault.emptyTrash()
            refreshFromVault()
        } catch {
            fail(error)
        }
    }

    /// Permanently deletes notes that have been in the trash longer than the retention period.
    private func purgeExpiredTrash() {
        guard let vault, trashRetentionDays > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(trashRetentionDays) * 86_400)
        do {
            if try vault.purgeTrash(deletedBefore: cutoff) > 0 { refreshFromVault() }
        } catch {
            fail(error)
        }
    }

    private func flushPendingSave(_ id: UUID) {
        if draft?.id == id { commitDraft() }
        guard pendingSaves[id] != nil else { return }
        pendingSaves[id]?.cancel()
        persist(id)
    }

    // MARK: - Navigation and links

    func openNote(_ id: UUID) {
        guard notes[id] != nil else { return }
        if let current = selectedNoteID, current != id {
            backStack.append(current)
            if backStack.count > 50 { backStack.removeFirst() }
        }
        if !visibleNotes.contains(where: { $0.id == id }) {
            selection = .all
            searchText = ""
        }
        selectedNoteID = id
    }

    func goBack() {
        while let previous = backStack.popLast() {
            guard notes[previous] != nil else { continue }
            selectedNoteID = previous
            return
        }
    }

    /// Opens the note a `[[link]]` points at, creating it (next to the current note) when it does not exist yet.
    func openLink(_ target: String) {
        if let note = linkIndex.resolve(target).flatMap({ notes[$0] }) {
            openNote(note.id)
            return
        }
        // An id link never creates a note: the target was deleted or has not arrived by sync yet.
        guard !target.hasPrefix("id:") else {
            infoMessage = L10n.tr("A hivatkozott jegyzet nem található (törölték vagy még nem szinkronizálódott).")
            return
        }
        let current = selectedNoteID
        let folder = current.flatMap { notes[$0]?.folderID }
        if let current { backStack.append(current) }
        createNote(title: target, folderID: folder)
    }

    func backlinks(for id: UUID) -> [Note] {
        guard let note = notes[id] else { return [] }
        return linkIndex.backlinks(to: note.id).compactMap { notes[$0] }.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    /// Replaces the note's content with an earlier revision. The current state stays in the history.
    func restoreRevision(_ revision: NoteRevision, in id: UUID) {
        guard let vault else { return }
        if draft?.id == id { commitDraft() }
        pendingSaves[id]?.cancel()
        persist(id)
        do {
            let restored = try vault.restoreRevision(revision.id, in: id)
            store(restored)
        } catch {
            fail(error)
        }
    }

    /// Non-destructive alternative: creates a new note from an earlier revision.
    func createNote(from revision: NoteRevision, basedOn id: UUID) {
        let folder = notes[id]?.folderID
        guard let newID = createNote(title: L10n.tr("%@ (korábbi verzió)", revision.title), folderID: folder) else { return }
        updateNote(newID) {
            $0.body = revision.body
            $0.tags = revision.tags
        }
    }

    func addTag(_ raw: String, to id: UUID) {
        let tag = Tag.normalize(raw)
        guard !tag.isEmpty else { return }
        updateNote(id) { if !$0.tags.contains(tag) { $0.tags.append(tag) } }
    }

    /// Removes the tag from every note that has it.
    func deleteTag(_ tag: String) {
        for id in liveNotes.filter({ $0.tags.contains(tag) }).map(\.id) {
            removeTag(tag, from: id)
        }
        if selection == .tag(tag) { selection = .all }
    }

    func removeTag(_ tag: String, from id: UUID) {
        updateNote(id) { $0.tags.removeAll { $0 == tag } }
    }

    private func persist(_ id: UUID) {
        pendingSaves[id] = nil
        guard let note = notes[id] else { return }
        let oldTitle = vault?.notes[id]?.title
        do {
            if let saved = try vault?.save(note) { notes[id]?.revisions = saved.revisions }
        } catch {
            fail(error)
            return
        }
        if let oldTitle, oldTitle != note.title { propagateRename(of: id, from: oldTitle, to: note.title) }
    }

    /// Keeps links working after a rename: id links get the new label, `[[Old title]]` links follow
    /// the note unless another live note still has the old title.
    private func propagateRename(of id: UUID, from oldTitle: String, to newTitle: String) {
        let rewriteTitleLinks = linkIndex.resolve(oldTitle) == nil
        var affected = linkIndex.backlinks(to: id)
        if rewriteTitleLinks { affected.formUnion(linkIndex.linkers(ofTitle: oldTitle)) }
        affected.remove(id)
        for linkerID in affected {
            guard let linker = notes[linkerID], !linker.isTrashed,
                  let body = NoteLinks.rewriteAfterRename(
                      in: linker.body, noteID: id, from: oldTitle, to: newTitle, rewriteTitleLinks: rewriteTitleLinks)
            else { continue }
            updateNote(linkerID) { $0.body = body }
        }
    }

    private func flushPendingSaves() {
        commitDraft()
        for id in Array(pendingSaves.keys) {
            pendingSaves[id]?.cancel()
            persist(id)
        }
    }

    // MARK: - Folders

    func createFolder(name: String, parentID: UUID?) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let vault, !trimmed.isEmpty else { return }
        do {
            let folder = Folder(name: trimmed, parentID: parentID)
            try vault.save(folder)
            folders[folder.id] = folder
            if let parentID { collapsedFolders.remove(parentID) }
        } catch {
            fail(error)
        }
    }

    func moveFolder(_ id: UUID, to parentID: UUID?) {
        guard let vault, var folder = folders[id], folder.parentID != parentID, id != parentID else { return }
        if let parentID, descendantIDs(of: id).contains(parentID) { return }
        folder.parentID = parentID
        folder.modifiedAt = Date()
        do {
            try vault.save(folder)
            folders[id] = folder
            if let parentID { collapsedFolders.remove(parentID) }
        } catch {
            fail(error)
        }
    }

    func setFolderStyle(_ id: UUID, icon: String?, color: String?, level: Int) {
        guard let vault, var folder = folders[id] else { return }
        folder.icon = icon
        folder.color = color
        folder.level = min(max(level, 0), Folder.maxLevel)
        folder.modifiedAt = Date()
        do {
            try vault.save(folder)
            folders[id] = folder
        } catch {
            fail(error)
        }
    }

    func toggleFolder(_ id: UUID) {
        if collapsedFolders.contains(id) { collapsedFolders.remove(id) } else { collapsedFolders.insert(id) }
    }

    /// Folder ids that are `id` or lie below it.
    func folderSubtree(_ id: UUID) -> Set<UUID> { descendantIDs(of: id).union([id]) }

    /// Number of notes per folder, including notes in its subfolders (the same set the list shows
    /// when the folder is selected). Notes whose folder no longer exists are not counted.
    var folderNoteCounts: [UUID: Int] {
        derived.value("folderCounts", version: contentVersion) { computeFolderNoteCounts() }
    }

    private func computeFolderNoteCounts() -> [UUID: Int] {
        var direct: [UUID: Int] = [:]
        for note in liveNotes {
            if let folderID = note.folderID, isLiveFolder(folderID) { direct[folderID, default: 0] += 1 }
        }
        var totals: [UUID: Int] = [:]
        for (folderID, count) in direct {
            var current: UUID? = folderID
            var visited: Set<UUID> = []
            while let id = current, visited.insert(id).inserted {
                totals[id, default: 0] += count
                current = folders[id]?.parentID
            }
        }
        return totals
    }

    var unfiledNoteCount: Int {
        derived.value("unfiled", version: contentVersion) { liveNotes.count(where: isUnfiled) }
    }

    // MARK: - Templates and daily note

    private func roleFolder(_ role: String) -> Folder? {
        folders.values.filter { $0.role == role && !$0.isTrashed }.min { $0.id.uuidString < $1.id.uuidString }
    }

    private func ensureRoleFolder(_ role: String, name: String, icon: String) -> UUID? {
        if let existing = roleFolder(role) { return existing.id }
        guard let vault else { return nil }
        let folder = Folder(name: name, icon: icon, role: role)
        do {
            try vault.save(folder)
            folders[folder.id] = folder
            return folder.id
        } catch {
            fail(error)
            return nil
        }
    }

    /// Built-in templates plus every live note in the templates folder.
    var templates: [NoteTemplate] {
        var result = NoteTemplate.builtIn
        if let folder = roleFolder(Folder.templatesRole) {
            let own = liveNotes.filter { $0.folderID == folder.id }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            result += own.map { NoteTemplate(id: $0.id.uuidString, name: $0.displayTitle, body: $0.body, tags: $0.tags) }
        }
        return result
    }

    func createNote(from template: NoteTemplate) {
        createNote(template: template)
    }

    /// Copies the note into the templates folder (created on first use).
    func saveAsTemplate(_ id: UUID) {
        guard let source = notes[id], let folder = ensureRoleFolder(Folder.templatesRole, name: L10n.tr("Sablonok"), icon: "doc.on.doc"),
              let copyID = createNote(title: source.title, folderID: folder) else { return }
        updateNote(copyID) {
            $0.body = source.body
            $0.tags = source.tags
        }
        selectedNoteID = id
        infoMessage = L10n.tr("Sablon elmentve a „%@” mappába.", folders[folder]?.name ?? "")
    }

    /// Opens today's note from the daily folder, creating it from the daily template on first use.
    func openDailyNote(for date: Date = Date()) {
        guard let folder = ensureRoleFolder(Folder.dailyRole, name: L10n.tr("Napi jegyzetek"), icon: "calendar") else { return }
        let title = DailyNote.title(for: date)
        if let existing = liveNotes.first(where: { $0.folderID == folder && $0.title == title }) {
            openNote(existing.id)
            return
        }
        let previous = selectedNoteID
        guard let id = createNote(title: title, folderID: folder, template: NoteTemplate.daily) else { return }
        if let previous { backStack.append(previous) }
        selection = .folder(folder)
        selectedNoteID = id
    }

    // MARK: - Tasks

    /// Line to scroll to once the editor of that note is on screen.
    @Published var pendingReveal: (noteID: UUID, line: Int)?

    /// Tasks and previews are parsed again only for the note that changed, not for every note on each keystroke.
    private var perNoteCache = PerNoteCache()

    private var allTasks: [NoteTask] {
        derived.value("tasks", version: contentVersion) {
            NoteSort.sorted(liveNotes, by: .modified, ascending: false).flatMap { perNoteCache.tasks(of: $0) }
        }
    }

    /// Short text shown under the title in the note list.
    func preview(of note: Note) -> String { perNoteCache.preview(of: note) }

    var openTaskCount: Int {
        derived.value("openTasks", version: contentVersion) { allTasks.count(where: { !$0.isDone }) }
    }

    func taskGroups(includeDone: Bool) -> [(note: Note, tasks: [NoteTask])] {
        var order: [UUID] = []
        var grouped: [UUID: [NoteTask]] = [:]
        for task in allTasks where includeDone || !task.isDone {
            if grouped[task.noteID] == nil { order.append(task.noteID) }
            grouped[task.noteID, default: []].append(task)
        }
        return order.compactMap { id in notes[id].map { ($0, grouped[id] ?? []) } }
    }

    func setTask(_ task: NoteTask, done: Bool) {
        guard let body = notes[task.noteID].flatMap({ NoteTasks.setDone(done, atLine: task.line, in: $0.body) }) else { return }
        updateNote(task.noteID) { $0.body = body }
    }

    func openTask(_ task: NoteTask) {
        openNote(task.noteID)
        pendingReveal = (task.noteID, task.line)
    }

    func isLiveFolder(_ id: UUID) -> Bool { folders[id].map { !$0.isTrashed } ?? false }

    /// Live notes without a usable folder: none set, or one that is missing or in the trash
    /// (which can happen when another device trashed the folder meanwhile).
    func isUnfiled(_ note: Note) -> Bool { note.folderID.map { !isLiveFolder($0) } ?? true }

    /// Folder name shown for a trashed note, so the trash tells where it came from.
    func folderName(of note: Note) -> String? { note.folderID.flatMap { folders[$0]?.name } }

    /// Display rows without the contents of collapsed folders.
    var visibleFolderRows: [(folder: Folder, depth: Int, hasChildren: Bool)] {
        let parents = Set(folders.values.filter { !$0.isTrashed }.compactMap(\.parentID))
        var result: [(folder: Folder, depth: Int, hasChildren: Bool)] = []
        var hiddenBelow: Int?
        for row in folderRows {
            if let limit = hiddenBelow {
                if row.depth > limit { continue }
                hiddenBelow = nil
            }
            result.append((row.folder, row.depth, parents.contains(row.folder.id)))
            if collapsedFolders.contains(row.folder.id) { hiddenBelow = row.depth }
        }
        return result
    }

    func renameFolder(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let vault, var folder = folders[id], !trimmed.isEmpty else { return }
        folder.name = trimmed
        folder.modifiedAt = Date()
        do {
            try vault.save(folder)
            folders[id] = folder
        } catch {
            fail(error)
        }
    }

    /// Moves the folder, its subfolders and all their notes to the trash.
    func deleteFolder(_ id: UUID) {
        guard let vault else { return }
        let subtree = folderSubtree(id)
        for note in liveNotes where note.folderID.map(subtree.contains) == true { flushPendingSave(note.id) }
        do {
            try vault.moveFolderToTrash(id)
            if case .folder(let selected) = selection, subtree.contains(selected) { selection = .all }
            refreshFromVault()
        } catch {
            fail(error)
        }
    }

    func moveNote(_ id: UUID, to folderID: UUID?) {
        updateNote(id) { $0.folderID = folderID }
    }

    /// Folders in depth-first display order with their nesting depth.
    var folderRows: [(folder: Folder, depth: Int)] {
        derived.value("folderRows", version: contentVersion) { computeFolderRows() }
    }

    private func computeFolderRows() -> [(folder: Folder, depth: Int)] {
        func rows(parent: UUID?, depth: Int) -> [(Folder, Int)] {
            folders.values.filter { $0.parentID == parent && !$0.isTrashed }
                .sorted {
                    $0.level != $1.level
                        ? $0.level > $1.level
                        : $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                .flatMap { [($0, depth)] + rows(parent: $0.id, depth: depth + 1) }
        }
        return rows(parent: nil, depth: 0).map { (folder: $0.0, depth: $0.1) }
    }

    var tagCounts: [(tag: String, count: Int)] {
        derived.value("tagCounts", version: contentVersion) { computeTagCounts() }
    }

    private func computeTagCounts() -> [(tag: String, count: Int)] {
        Dictionary(grouping: liveNotes.flatMap(\.tags), by: { $0 })
            .map { (tag: $0.key, count: $0.value.count) }
            .sorted { $0.tag < $1.tag }
    }

    /// The note list for the current sidebar selection, search and sort. Several views read it
    /// per render, so it is computed once per change of its inputs.
    var visibleNotes: [Note] {
        let key = "\(contentVersion)|\(selection)|\(sortKey.rawValue)|\(sortAscending)|" + searchText
        if let cached = visibleCache, cached.key == key { return cached.notes }
        let fresh = computeVisibleNotes()
        visibleCache = (key, fresh)
        return fresh
    }

    private func computeVisibleNotes() -> [Note] {
        var tag: String?
        var folderIDs: Set<UUID>?
        var allowed = Set(liveNotes.map(\.id))
        switch selection {
        case .all: break
        case .tag(let value): tag = value
        case .folder(let id): folderIDs = descendantIDs(of: id).union([id])
        case .unfiled: allowed = Set(liveNotes.filter(isUnfiled).map(\.id))
        case .tasks: break
        case .trash: allowed = Set(notes.values.filter(\.isTrashed).map(\.id))
        }
        let found = index.search(query: searchText, tag: tag, folderIDs: folderIDs, allowedIDs: allowed).compactMap { notes[$0] }
        if selection == .trash, searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            return found.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        }
        // While searching, the relevance order from the index applies.
        return searchText.trimmingCharacters(in: .whitespaces).isEmpty
            ? NoteSort.sorted(found, by: sortKey, ascending: sortAscending)
            : found
    }

    private func descendantIDs(of id: UUID) -> Set<UUID> {
        let children = folders.values.filter { $0.parentID == id }.map(\.id)
        return children.reduce(into: Set(children)) { $0.formUnion(descendantIDs(of: $1)) }
    }

    // MARK: - Attachments

    func addAttachments(_ urls: [URL], to id: UUID) {
        guard let vault else { return }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let ref = try vault.addAttachment(data: Data(contentsOf: url), fileName: url.lastPathComponent)
                updateNote(id) { $0.attachments.append(ref) }
            } catch {
                fail(error)
            }
        }
    }

    // MARK: - Inline images

    /// Stores images as attachments of the note and returns the Markdown that shows them inline.
    func addInlineImages(_ images: [(data: Data, fileName: String)], to id: UUID) -> String {
        guard let vault, notes[id] != nil else { return "" }
        var snippets: [String] = []
        for image in images {
            do {
                let ref = try vault.addAttachment(data: image.data, fileName: image.fileName)
                updateNote(id) { $0.attachments.append(ref) }
                snippets.append(InlineImages.markdown(for: ref))
            } catch {
                fail(error)
            }
        }
        return snippets.joined(separator: "\n\n")
    }

    /// Image files become inline images, other files plain attachments. Returns the Markdown to insert.
    func addDroppedFiles(_ urls: [URL], to id: UUID) -> String {
        var images: [(data: Data, fileName: String)] = []
        var others: [URL] = []
        for url in urls where url.isFileURL {
            guard InlineImages.isImage(fileName: url.lastPathComponent) else { others.append(url); continue }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url), data.count <= Vault.maxAttachmentSize {
                images.append((data, url.lastPathComponent))
            } else {
                others.append(url)
            }
        }
        if !others.isEmpty { addAttachments(others, to: id) }
        return addInlineImages(images, to: id)
    }

    /// Decrypts and decodes an image attachment of the note in memory (downscaled for display).
    /// Only the note's own attachments can be shown.
    func inlineImage(_ attachmentID: UUID, in noteID: UUID) -> NSImage? {
        guard let vault, let ref = notes[noteID]?.attachments.first(where: { $0.id == attachmentID }) else { return nil }
        if let cached = imageCache.object(forKey: attachmentID as NSUUID) { return cached }
        guard let data = try? vault.attachmentData(ref), let image = Self.decodeImage(data) else { return nil }
        imageCache.setObject(image, forKey: attachmentID as NSUUID)
        return image
    }

    private static func decodeImage(_ data: Data, maxPixels: Int = 2400) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    func exportAttachment(_ ref: AttachmentRef) {
        guard let vault else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ref.fileName
        panel.message = L10n.tr("A mentett fájl titkosítatlan lesz.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try vault.attachmentData(ref).write(to: url, options: .atomic) } catch { fail(error) }
    }

    func removeAttachment(_ ref: AttachmentRef, from id: UUID) {
        updateNote(id) { $0.attachments.removeAll { $0.id == ref.id } }
        try? vault?.removeAttachment(ref)
    }

    // MARK: - Sync, auto-lock

    private func refreshFromVault() {
        guard let vault else { return }
        var merged = vault.notes
        for id in pendingSaves.keys {
            if let local = notes[id] { merged[id] = local }
        }
        // Update the indexes only for notes that changed (a sync usually touches a few notes).
        let previous = notes
        for (id, note) in merged where previous[id] != note {
            index.upsert(note)
            linkIndex.upsert(note)
        }
        for id in previous.keys where merged[id] == nil {
            index.remove(id)
            linkIndex.remove(id)
        }
        notes = merged
        folders = vault.folders
        unreadableCount = vault.unreadableFiles.count
        integrityIssues = vault.integrityIssues
        pendingDevices = vault.pendingDevices()
        if let selected = selectedNoteID, notes[selected] == nil { selectedNoteID = nil }
    }

    /// Re-signs the manifest from the files on disk after the user reviewed the integrity warnings.
    func acceptIntegrityState() {
        guard let vault else { return }
        do {
            try vault.acceptCurrentState()
            refreshFromVault()
        } catch {
            fail(error)
        }
    }

    private func startBackgroundWork() {
        stopBackgroundWork()
        lastActivity = Date()
        activityMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved]) { [weak self] event in
            self?.lastActivity = Date()
            return event
        }
        backgroundTasks.append(Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.phase == .unlocked else { return }
                if self.vault?.syncFromDisk() == true { self.refreshFromVault() }
                self.autoBackupIfDue()
                ticks += 1
                if ticks % 720 == 0 { self.purgeExpiredTrash() }
                if ticks % 3 == 0, self.autoLockMinutes > 0,
                   Date().timeIntervalSince(self.lastActivity) > Double(self.autoLockMinutes) * 60 {
                    self.lock()
                    return
                }
            }
        })
    }

    private func stopBackgroundWork() {
        backgroundTasks.forEach { $0.cancel() }
        backgroundTasks = []
        if let monitor = activityMonitor { NSEvent.removeMonitor(monitor) }
        activityMonitor = nil
    }

    private func observeSystemEvents() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lock() }
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.lock() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushPendingSaves() }
        }
    }

    // MARK: - Errors

    private func perform(_ work: @escaping () async throws -> Void) async {
        isBusy = true
        defer { isBusy = false }
        do { try await work() } catch { fail(error) }
    }

    private func fail(_ error: Error) {
        if let vaultError = error as? VaultError, vaultError == .cancelled { return }
        errorMessage = error.localizedDescription
    }
}

/// Values derived from notes and folders, recomputed only after they change.
/// Memory only, like the notes themselves; cleared on lock.
@MainActor
/// Results that depend only on one note's body, kept until the body changes.
struct PerNoteCache {
    private var tasks: [UUID: (body: String, value: [NoteTask])] = [:]
    private var previews: [UUID: (body: String, value: String)] = [:]

    mutating func tasks(of note: Note) -> [NoteTask] {
        if let hit = tasks[note.id], hit.body == note.body { return hit.value }
        let value = NoteTasks.tasks(in: note)
        tasks[note.id] = (note.body, value)
        return value
    }

    mutating func preview(of note: Note) -> String {
        if let hit = previews[note.id], hit.body == note.body { return hit.value }
        let value = NotePreview.summary(of: note.body)
        previews[note.id] = (note.body, value)
        return value
    }

    mutating func forget(_ id: UUID) {
        tasks[id] = nil
        previews[id] = nil
    }
}

final class DerivedCache {
    private var version = -1
    private var values: [String: Any] = [:]

    func value<T>(_ name: String, version: Int, _ make: () -> T) -> T {
        if version != self.version {
            values.removeAll()
            self.version = version
        }
        if let cached = values[name] as? T { return cached }
        let fresh = make()
        values[name] = fresh
        return fresh
    }

    func clear() {
        values.removeAll()
        version = -1
    }
}
