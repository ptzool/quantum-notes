import AppKit
import QuantumNotesCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if !DEBUG
        ProcessHardening.apply()
        #endif
        ScreenProtection.install()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        ClipboardGuard.clearIfOwned()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct QuantumNotesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppState()
    @StateObject private var ai = AIAssistant()

    var body: some Scene {
        WindowGroup("Quantum Notes") {
            RootView()
                .environmentObject(app)
                .environmentObject(ai)
                .frame(minWidth: 960, minHeight: 600)
                .task {
                    ai.attach(app)
                    await app.bootstrap()
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Új jegyzet") { app.createNote() }
                    .keyboardShortcut("n")
                    .disabled(app.phase != .unlocked)
                Button("Mai napi jegyzet") { app.openDailyNote() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(app.phase != .unlocked)
                Button("Kapcsolati gráf") { app.showGraph = true }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(app.phase != .unlocked)
                Button("Zárolás") { app.lock() }
                    .keyboardShortcut("l")
                    .disabled(app.phase != .unlocked)
            }
            CommandGroup(replacing: .importExport) {
                Button("Importálás Joplinból…") { app.chooseJoplinImport() }
                    .disabled(app.phase != .unlocked)
            }
        }

        Settings {
            SettingsView().environmentObject(app).environmentObject(ai)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        VStack(spacing: 0) {
            if app.fileVaultOff, !app.fileVaultWarningHidden { FileVaultBanner() }
            Group {
                switch app.phase {
                case .setup: SetupView()
                case .locked: LockedView()
                case .needsClientKey: ClientKeyView()
                case .unlocked: MainView()
                }
            }
            .frame(maxHeight: .infinity)
        }
        .overlay { if app.isBusy { ProgressView().controlSize(.large).padding(24).background(.regularMaterial, in: .rect(cornerRadius: 12)) } }
        .alert("Hiba", isPresented: Binding(get: { app.errorMessage != nil }, set: { if !$0 { app.errorMessage = nil } })) {
            Button("OK") { app.errorMessage = nil }
        } message: {
            Text(app.errorMessage ?? "")
        }
        .alert("Információ", isPresented: Binding(get: { app.infoMessage != nil }, set: { if !$0 { app.infoMessage = nil } })) {
            Button("OK") { app.infoMessage = nil }
        } message: {
            Text(app.infoMessage ?? "")
        }
        .sheet(isPresented: Binding(get: { app.sharesToShow != nil }, set: { if !$0 { app.sharesToShow = nil } })) {
            SharesSheet(shares: app.sharesToShow ?? [])
        }
        .sheet(isPresented: Binding(get: { app.recoveryKeyToShow != nil }, set: { if !$0 { app.recoveryKeyToShow = nil } })) {
            RecoveryKeySheet(key: app.recoveryKeyToShow ?? "")
        }
    }
}

/// Shown when FileVault is off: swap, the sleep image and temporary files could then hold
/// decrypted note text in plain form on the disk.
private struct FileVaultBanner: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.lock").foregroundStyle(.orange)
            Text("A FileVault ki van kapcsolva. A széf fájljai így is titkosítottak, de a rendszer által lemezre írt memóriatartalom (swap, alvási kép, ideiglenes fájlok) titkosítatlan maradhat.")
                .font(.callout)
            Spacer()
            Button("FileVault beállítása…") { app.openFileVaultSettings() }
            Button { app.fileVaultWarningHidden = true } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Elrejtés a következő indításig")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.orange.opacity(0.15))
    }
}
