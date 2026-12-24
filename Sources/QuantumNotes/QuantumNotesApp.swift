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

    var body: some Scene {
        WindowGroup("Quantum Notes") {
            RootView()
                .environmentObject(app)
                .frame(minWidth: 960, minHeight: 600)
                .task { await app.bootstrap() }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Új jegyzet") { app.createNote() }
                    .keyboardShortcut("n")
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
            SettingsView().environmentObject(app)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Group {
            switch app.phase {
            case .setup: SetupView()
            case .locked: LockedView()
            case .needsClientKey: ClientKeyView()
            case .unlocked: MainView()
            }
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
