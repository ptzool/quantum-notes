import AppKit

/// Copies secrets to the pasteboard as concealed items and clears them again.
@MainActor
enum ClipboardGuard {
    static let clearDelay: TimeInterval = 60
    private static var ownedChangeCount: Int?
    private static var clearTask: Task<Void, Never>?
    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static func copySecret(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: concealedType)
        ownedChangeCount = pasteboard.changeCount
        clearTask?.cancel()
        clearTask = Task {
            try? await Task.sleep(for: .seconds(clearDelay))
            guard !Task.isCancelled else { return }
            clearIfOwned()
        }
    }

    /// Clears the pasteboard only if it still holds what this app put there.
    static func clearIfOwned() {
        clearTask?.cancel()
        clearTask = nil
        guard let owned = ownedChangeCount else { return }
        ownedChangeCount = nil
        if NSPasteboard.general.changeCount == owned { NSPasteboard.general.clearContents() }
    }
}

/// Excludes every app window from screenshots, screen recording and screen sharing.
@MainActor
enum ScreenProtection {
    static func install() {
        NSApp.windows.forEach(protect)
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { protect(window) }
        }
    }

    private static func protect(_ window: NSWindow) {
        window.sharingType = .none
    }
}
