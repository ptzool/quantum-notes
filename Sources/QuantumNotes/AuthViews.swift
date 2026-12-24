import AppKit
import QuantumNotesCore
import SwiftUI

private struct AuthCard<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 52))
                .foregroundStyle(.tint)
            Text(LocalizedStringKey(title)).font(.title.bold())
            Text(LocalizedStringKey(subtitle))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            content.frame(maxWidth: 380)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A backup waiting for credentials: the file and the folder it will be restored into.
private struct PendingRestore: Identifiable {
    let id = UUID()
    let archive: URL
    let directory: URL
}

struct SetupView: View {
    @EnvironmentObject private var app: AppState
    @LocalState private var password = ""
    @LocalState private var confirmation = ""
    @LocalState private var pendingRestore: PendingRestore?

    var body: some View {
        AuthCard(
            title: "Quantum Notes",
            subtitle: "Új titkosított széf létrehozása. A jegyzetek ML-KEM-1024 / AES-256 védelemmel, kizárólag ezen az eszközön tárolt kliens kulccsal és a jelszavaddal oldhatók fel."
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Széf helye").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(app.vaultURL.path).lineLimit(1).truncationMode(.middle).font(.callout.monospaced())
                    Spacer()
                    Button("Módosítás…") { chooseFolder() }
                }
                Text("Szinkronhoz válassz iCloud Drive vagy Syncthing mappát. A mappában csak titkosított fájlok vannak.")
                    .font(.caption).foregroundStyle(.secondary)

                if Vault.exists(at: app.vaultURL) {
                    Text("Ebben a mappában már van széf.").foregroundStyle(.orange)
                } else {
                    SecureField("Jelszó (min. 12 karakter)", text: $password)
                    SecureField("Jelszó újra", text: $confirmation)
                    Button("Széf létrehozása") {
                        Task { await app.createVault(password: password, confirmation: confirmation) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(password.isEmpty)
                    .keyboardShortcut(.defaultAction)
                }
                Divider()
                Button("Visszaállítás mentésből…") { restore() }
                    .sheet(item: $pendingRestore) { pending in
                        RestoreCredentialsSheet(pending: pending)
                    }
            }
            .textFieldStyle(.roundedBorder)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = L10n.tr("Válaszd ki a széf mappáját (új vagy meglévő).")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await app.chooseVaultFolder(url) }
    }

    private func restore() {
        let open = NSOpenPanel()
        open.message = L10n.tr("Válaszd ki a .qnbackup mentésfájlt.")
        guard open.runModal() == .OK, let archive = open.url else { return }
        let target = NSOpenPanel()
        target.canChooseDirectories = true
        target.canChooseFiles = false
        target.canCreateDirectories = true
        target.message = L10n.tr("Válaszd ki az üres mappát, ahová a széf visszaáll.")
        guard target.runModal() == .OK, let directory = target.url else { return }
        pendingRestore = PendingRestore(archive: archive, directory: directory.appendingPathComponent("Vault"))
    }
}

struct LockedView: View {
    @EnvironmentObject private var app: AppState
    @LocalState private var password = ""

    var body: some View {
        AuthCard(title: "Zárolt széf", subtitle: "Add meg a jelszavad a jegyzetek feloldásához.") {
            VStack(spacing: 12) {
                SecureField("Jelszó", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submit)
                Button("Feloldás", action: submit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty)
                if app.biometricEnabled {
                    Button { Task { await app.unlockWithBiometrics() } } label: {
                        Label("Feloldás Touch ID-val", systemImage: "touchid")
                    }
                }
            }
        }
        .task {
            if app.biometricEnabled { await app.unlockWithBiometrics() }
        }
    }

    private func submit() {
        let value = password
        password = ""
        Task { await app.unlock(password: value) }
    }
}

struct ClientKeyView: View {
    @EnvironmentObject private var app: AppState
    @LocalState private var recoveryKey = ""

    var body: some View {
        AuthCard(
            title: "Hiányzó kliens kulcs",
            subtitle: "Ezen az eszközön még nincs kliens kulcs ehhez a széfhez. Add meg a helyreállítási kulcsot, vagy kérj jóváhagyást egy már feloldott eszközről."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Helyreállítási kulcs, vagy a részek soronként", text: $recoveryKey, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                Button("Kulcs mentése") { Task { await app.submitRecoveryKey(recoveryKey) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(recoveryKey.isEmpty)
                Divider()
                if let fingerprint = app.enrollmentFingerprint {
                    Text("Jóváhagyásra várakozás. Ellenőrizd, hogy a másik eszközön ez az ujjlenyomat látszik:")
                        .font(.callout)
                    Text(fingerprint).font(.title3.monospaced().bold()).textSelection(.enabled)
                    ProgressView().controlSize(.small)
                } else {
                    Button("Eszköz jóváhagyásának kérése (ML-KEM)") { Task { await app.requestEnrollment() } }
                }
            }
        }
    }
}

struct RecoveryKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    let key: String
    @LocalState private var confirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Helyreállítási kulcs", systemImage: "key.fill").font(.title2.bold())
            Text("Ez a 256 bites kliens kulcs. Jelszó mellett ez kell a széf megnyitásához új eszközön vagy a Kulcstár elvesztése után. Nyomtasd ki vagy tárold offline, biztonságos helyen. Senki nem tudja újra előállítani.")
            Text(key)
                .font(.title3.monospaced().bold())
                .textSelection(.enabled)
                .padding()
                .frame(maxWidth: .infinity)
                .background(.quaternary, in: .rect(cornerRadius: 8))
            Toggle("Elmentettem a kulcsot biztonságos helyre.", isOn: $confirmed)
            HStack {
                Button("Másolás") {
                    ClipboardGuard.copySecret(key)
                }
                Spacer()
                Button("Kész") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!confirmed)
            }
        }
        .padding(28)
        .frame(width: 520)
        .interactiveDismissDisabled()
    }
}

struct SharesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let shares: [String]
    @LocalState private var confirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Helyreállítási kulcs részei", systemImage: "square.split.2x2").font(.title2.bold())
            Text("Add mindegyik részt más-más embernek vagy helyre. A megadott számú rész együtt visszaállítja a kulcsot, kevesebb semmit sem árul el róla. Visszaállításkor a részeket soronként illeszd a helyreállítási kulcs mezőbe.")
            ForEach(Array(shares.enumerated()), id: \.offset) { index, share in
                HStack {
                    Text("\(index + 1).").bold()
                    Text(share).font(.callout.monospaced()).textSelection(.enabled)
                    Spacer()
                    Button("Másolás") { ClipboardGuard.copySecret(share) }
                }
            }
            Toggle("Szétosztottam és eltettem a részeket.", isOn: $confirmed)
            HStack {
                Spacer()
                Button("Kész") { dismiss() }.buttonStyle(.borderedProminent).disabled(!confirmed)
            }
        }
        .padding(28)
        .frame(width: 640)
        .interactiveDismissDisabled()
    }
}

/// Asks for the credentials that prove the backup belongs to the user's vault.
private struct RestoreCredentialsSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    let pending: PendingRestore
    @LocalState private var password = ""
    @LocalState private var recoveryKey = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Visszaállítás mentésből", systemImage: "externaldrive.badge.checkmark").font(.title3.bold())
            Text(pending.archive.lastPathComponent).font(.callout.monospaced()).foregroundStyle(.secondary)
            Text("A mentés csak akkor áll vissza, ha a jelszó és a kliens kulcs megnyitja, és a mentést ugyanennek a széfnek a kulcsa írta alá. Különben egyetlen fájl sem íródik ki.")
                .font(.callout)
            SecureField("Jelszó", text: $password).textFieldStyle(.roundedBorder)
            TextField("Helyreállítási kulcs (üresen hagyható, ha ezen a Macen már használtad a széfet)", text: $recoveryKey, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
            HStack {
                Spacer()
                Button("Mégse") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Visszaállítás") {
                    let (value, key) = (password, recoveryKey)
                    password = ""
                    recoveryKey = ""
                    dismiss()
                    Task { await app.restoreBackup(from: pending.archive, into: pending.directory, password: value, recoveryKey: key) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}
