import AppKit
import QuantumNotesCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("Általános", systemImage: "gearshape") }
            SecuritySettings().tabItem { Label("Biztonság", systemImage: "lock.shield") }
            BackupSettings().tabItem { Label("Biztonsági mentés", systemImage: "externaldrive") }
            AISettings().tabItem { Label("AI", systemImage: "sparkles") }
        }
        .frame(width: 560, height: 420)
        .environmentObject(app)
    }
}

private struct LockedNotice: View {
    var body: some View {
        ContentUnavailableView("Zárolt széf", systemImage: "lock", description: Text("Oldd fel a széfet a beállításokhoz."))
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject private var app: AppState
    @AppStorage(ScreenProtection.defaultsKey) private var blockScreenCapture = true

    var body: some View {
        Form {
            Picker("Automatikus zárolás", selection: $app.autoLockMinutes) {
                ForEach([1, 2, 5, 10, 30], id: \.self) { Text(L10n.tr("%lld perc inaktivitás után", $0)).tag($0) }
            }
            Picker("Nyelv", selection: $app.language) {
                Text("Rendszer").tag("system")
                Text(verbatim: "Magyar").tag("hu")
                Text(verbatim: "English").tag("en")
                Text(verbatim: "Deutsch").tag("de")
            }
            Text("Az új nyelv az alkalmazás újraindítása után lép érvénybe.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Kuka automatikus ürítése", selection: $app.trashRetentionDays) {
                Text(L10n.tr("%lld nap után", 7)).tag(7)
                Text(L10n.tr("%lld nap után", 30)).tag(30)
                Text(L10n.tr("%lld nap után", 90)).tag(90)
                Text("Soha").tag(0)
            }
            Toggle("Képernyőkép és képernyőfelvétel tiltása", isOn: $blockScreenCapture)
                .onChange(of: blockScreenCapture) { ScreenProtection.refresh() }
            Text("Bekapcsolva az alkalmazás ablakai nem jelennek meg képernyőképeken, felvételeken és képernyőmegosztásban. Kikapcsolva a jegyzeteid láthatóvá válnak ezekben.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Jegyzetek előzményeinek rögzítése", isOn: $app.recordHistory)
            Text("A módosítások verziói a jegyzettel együtt, titkosítva tárolódnak. Kikapcsolva a meglévő előzmények megmaradnak, újak nem keletkeznek. Az oldalsó panelt az eszköztár óra gombjával lehet megnyitni.")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("Verzió") {
                Text(AppVersion.display).textSelection(.enabled)
            }
            LabeledContent("Széf helye") {
                Text(app.vaultURL.path).font(.callout.monospaced()).lineLimit(2).textSelection(.enabled)
            }
            Button("Megnyitás a Finderben") { NSWorkspace.shared.activateFileViewerSelecting([app.vaultURL]) }
            Text("Szinkronhoz helyezd a széf mappát iCloud Drive-ba vagy más szinkronmappába. Mellette a kliens kulcs eszközönként külön marad, a szinkronmappában csak titkosított fájlok vannak. Alvó módban, képernyőzároláskor és felhasználóváltáskor a széf automatikusan zárol.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

private struct SecuritySettings: View {
    @EnvironmentObject private var app: AppState
    @LocalState private var current = ""
    @LocalState private var new = ""
    @LocalState private var confirmation = ""
    @LocalState private var revealPassword = ""
    @LocalState private var rotationPassword = ""
    @LocalState private var kdfPassword = ""
    @LocalState private var shareThreshold = 2
    @LocalState private var shareCount = 3
    @LocalState private var pendingRotation: RotationKind?

    var body: some View {
        if app.phase != .unlocked {
            LockedNotice()
        } else {
            Form {
                Section("Touch ID") {
                    Toggle("Feloldás Touch ID-val", isOn: Binding(get: { app.biometricEnabled }, set: { app.setBiometricEnabled($0) }))
                }
                Section("Jelszó-kulcsszármaztatás") {
                    LabeledContent("Jelenlegi") { Text(app.kdfDescription).textSelection(.enabled) }
                    if app.kdfOutdated {
                        Text("Ez a széf még a régi PBKDF2 eljárást használja. Az Argon2id sokkal drágábbá teszi a jelszó próbálgatását videókártyán. A frissítés a jelszót és a jegyzeteket nem változtatja meg; a jelszócsere is automatikusan frissít.")
                            .font(.caption).foregroundStyle(.secondary)
                        SecureField("Jelszó a frissítéshez", text: $kdfPassword)
                        Button("Frissítés Argon2id-re") {
                            let value = kdfPassword
                            kdfPassword = ""
                            Task { await app.upgradeKDF(password: value) }
                        }
                        .disabled(kdfPassword.isEmpty)
                    }
                }
                Section("Jelszó módosítása") {
                    SecureField("Jelenlegi jelszó", text: $current)
                    SecureField("Új jelszó", text: $new)
                    SecureField("Új jelszó újra", text: $confirmation)
                    Button("Módosítás") {
                        guard new == confirmation else { app.errorMessage = L10n.tr("A két új jelszó nem egyezik."); return }
                        let (old, next) = (current, new)
                        (current, new, confirmation) = ("", "", "")
                        Task { await app.changePassword(current: old, new: next) }
                    }
                    .disabled(current.isEmpty || new.isEmpty)
                }
                Section("Helyreállítási kulcs") {
                    SecureField("Jelszó a megjelenítéshez", text: $revealPassword)
                    Button("Kulcs megjelenítése") {
                        let value = revealPassword
                        revealPassword = ""
                        Task { await app.revealRecoveryKey(password: value) }
                    }
                    .disabled(revealPassword.isEmpty)
                }
                Section("Kulcsok forgatása") {
                    SecureField("Jelszó a művelethez", text: $rotationPassword)
                    Stepper(L10n.tr("Felosztás: %lld / %lld rész", shareThreshold, shareCount), onIncrement: {
                        if shareCount < 10 { shareCount += 1 }
                    }, onDecrement: {
                        if shareCount > 2 { shareCount -= 1; shareThreshold = min(shareThreshold, shareCount) }
                    })
                    Stepper(L10n.tr("Küszöb: %lld", shareThreshold), value: $shareThreshold, in: 2...max(2, shareCount))
                    Button("Helyreállítási kulcs felosztása") {
                        let (value, k, n) = (rotationPassword, shareThreshold, shareCount)
                        rotationPassword = ""
                        Task { await app.splitRecoveryKey(password: value, threshold: k, count: n) }
                    }
                    .disabled(rotationPassword.isEmpty)
                    Button("Fő kulcs cseréje (mindent újratitkosít)…") { pendingRotation = .master }
                        .disabled(rotationPassword.isEmpty)
                    Button("Kliens kulcs cseréje (eszközök újrapárosítása)…") { pendingRotation = .client }
                        .disabled(rotationPassword.isEmpty)
                    Text("Csere közben ne legyen megnyitva a széf más eszközön. A kliens kulcs cseréje után az összes párosított eszközt újra jóvá kell hagyni, és az új helyreállítási kulcsot el kell tenni.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Új eszközök jóváhagyása") {
                    if app.pendingDevices.isEmpty {
                        Text("Nincs várakozó kérés.").foregroundStyle(.secondary)
                    }
                    ForEach(app.pendingDevices) { device in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(device.name).font(.headline)
                            Text("Ujjlenyomat: \(device.fingerprint)").font(.callout.monospaced())
                            Text("Csak akkor hagyd jóvá, ha az új eszközön ugyanez az ujjlenyomat látszik.")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("Jóváhagyás") { Task { await app.approve(device) } }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .confirmationDialog(
                pendingRotation?.title ?? "", isPresented: Binding(get: { pendingRotation != nil }, set: { if !$0 { pendingRotation = nil } })
            ) {
                Button("Csere indítása", role: .destructive) {
                    let (value, kind) = (rotationPassword, pendingRotation)
                    rotationPassword = ""
                    pendingRotation = nil
                    Task {
                        if kind == .master { await app.rotateMasterKey(password: value) }
                        if kind == .client { await app.rotateClientKey(password: value) }
                    }
                }
                Button("Mégse", role: .cancel) { pendingRotation = nil }
            } message: {
                Text(pendingRotation?.warning ?? "")
            }
        }
    }
}

private enum RotationKind {
    case master, client

    var title: String { self == .master ? L10n.tr("Fő kulcs cseréje") : L10n.tr("Kliens kulcs cseréje") }
    var warning: String {
        self == .master
            ? L10n.tr("Minden jegyzet és melléklet újra lesz titkosítva. A művelet megszakítás után is folytatható, de közben ne zárd be az alkalmazást.")
            : L10n.tr("A régi kliens kulcs és a hozzá tartozó helyreállítási kulcs érvénytelen lesz, a párosított eszközöket újra kell jóváhagyni.")
    }
}

private struct AISettings: View {
    @EnvironmentObject private var ai: AIAssistant

    var body: some View {
        Form {
            Section("Ollama") {
                Toggle("AI blokkok futtatása Ollamával", isOn: $ai.enabled)
                Text("Egy jegyzetben az ```ai blokkba írt utasítást a helyi Ollama hajtja végre, az eredmény a blokk alá kerül. Csak az adott jegyzet szövege megy el, és csak a lenti címre.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Kapcsolat") {
                TextField("Cím", text: $ai.host, prompt: Text(verbatim: OllamaConfig.defaultHost))
                    .textFieldStyle(.roundedBorder)
                modelPicker
                if let error = ai.modelsError {
                    Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
                }
                Picker("Környezet mérete (token)", selection: $ai.contextLength) {
                    ForEach(OllamaConfig.contextLengths, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                }
                Text("Nagyobb környezet hosszabb jegyzetet enged, de több memóriát és időt kér a modelltől.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Más gépen futó Ollama engedélyezése", isOn: $ai.allowRemote)
                if ai.allowRemote {
                    Label("A jegyzet szövege titkosítatlanul megy a hálózaton a megadott címre. Csak megbízható, saját szervert adj meg.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Section {
                Text("Az Ollama a kapott szöveget titkosítatlanul látja, és a saját naplóiban vagy gyorsítótárában megőrizheti. A modell csak szöveget ad vissza, az alkalmazás semmit nem hajt végre belőle.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var modelPicker: some View {
        LabeledContent("Modell") {
            HStack {
                if ai.models.isEmpty {
                    TextField("Modell", text: $ai.model, prompt: Text(verbatim: "llama3.2")).labelsHidden()
                } else {
                    Picker("Modell", selection: $ai.model) {
                        if !ai.models.contains(ai.model) { Text(ai.model.isEmpty ? "–" : ai.model).tag(ai.model) }
                        ForEach(ai.models, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                }
                Button("Lista frissítése") { ai.refreshModels() }.disabled(ai.isLoadingModels)
                if ai.isLoadingModels { ProgressView().controlSize(.small) }
            }
        }
    }
}

private struct BackupSettings: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        if app.phase != .unlocked {
            LockedNotice()
        } else {
            Form {
                autoBackupSection
                Section("Importálás") {
                    Button("Importálás Joplinból…") { app.chooseJoplinImport() }
                    Text("Joplinban: Fájl › Exportálás › JEX vagy RAW. A jegyzetek, jegyzetfüzetek, címkék és mellékletek egy új mappába kerülnek, a jegyzetek közti hivatkozások [[…]] hivatkozásokká alakulnak. Az exportfájl titkosítatlan, importálás után érdemes törölni.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Kézi mentés") {
                    Text("A mentés egyetlen fájl, ami a titkosított széf fájljait tartalmazza, ML-DSA-87 aláírással. Megnyitásához ugyanaz a jelszó és kliens kulcs kell, mint a széfhez.")
                        .font(.callout)
                    Button("Mentés készítése…") {
                        let panel = NSSavePanel()
                        panel.nameFieldStringValue = "QuantumNotes-\(Date.now.formatted(.iso8601.year().month().day())).qnbackup"
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        Task { await app.exportBackup(to: url) }
                    }
                    Text("Visszaállítás: a zárolt/üres indítóképernyőn a „Visszaállítás mentésből…” gombbal.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }

    private var autoBackupSection: some View {
        Section("Automatikus mentés") {
            Toggle("Automatikus mentés", isOn: $app.autoBackupEnabled)
            LabeledContent("Mappa") {
                HStack {
                    Text(app.autoBackupPath ?? L10n.tr("nincs kiválasztva"))
                        .font(.callout.monospaced()).lineLimit(2).truncationMode(.middle)
                        .foregroundStyle(app.autoBackupPath == nil ? .secondary : .primary)
                    Button("Kiválasztás…") { chooseFolder() }
                }
            }
            Picker("Gyakoriság", selection: $app.autoBackupIntervalMinutes) {
                Text("15 percenként").tag(15)
                Text("Óránként").tag(60)
                Text("6 óránként").tag(360)
                Text("Naponta").tag(1440)
            }
            Picker("Megőrzött mentések", selection: $app.autoBackupKeep) {
                ForEach([3, 5, 10, 30, 100], id: \.self) { Text(L10n.tr("legutóbbi %lld", $0)).tag($0) }
            }
            HStack {
                Button("Mentés most") { app.backupNow() }
                    .disabled(app.autoBackupPath == nil || app.isBackingUp)
                if app.isBackingUp { ProgressView().controlSize(.small) }
            }
            if let error = app.lastBackupError {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
            } else if let date = app.lastBackupDate {
                Label(L10n.tr("Utolsó mentés: %@", date.formatted(.dateTime.year().month().day().hour().minute())), systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Csak feloldott széfnél fut, és csak ha volt változás az utolsó mentés óta. Zároláskor is készül egy mentés, ha maradt mentetlen változás. A régi automatikus mentések törlődnek a megadott darabszám fölött, a mappa más fájljaihoz nem nyúl. A mentések titkosítottak, külső meghajtón vagy szinkronmappában is tárolhatók.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L10n.tr("Kiválasztás")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        app.chooseAutoBackupFolder(url)
    }
}
