import Foundation

/// Local delay after repeated wrong passwords, shared by the app and `qn`.
///
/// This is a speed bump for someone at the Mac, not the main protection: the attempt counter
/// lives in the user's state folder (outside the synced vault) and that user can delete it.
/// Offline guessing is limited by Argon2id and the client key instead.
public struct UnlockThrottle {
    public static let freeAttempts = 3
    /// Waits after the 4th, 5th, … failure; the last value repeats.
    public static let delays: [TimeInterval] = [5, 15, 30, 60, 120, 300, 600, 900]

    private struct State: Codable {
        var failures = 0
        var lastFailure: Date?
    }

    private let url: URL

    public init(directory: URL, vaultID: UUID) {
        url = directory.appendingPathComponent("\(vaultID.uuidString).attempts")
    }

    public static func delay(afterFailures failures: Int) -> TimeInterval {
        guard failures > freeAttempts else { return 0 }
        return delays[min(failures - freeAttempts - 1, delays.count - 1)]
    }

    public var failures: Int { load().failures }

    /// Seconds until the next attempt is allowed (0 when allowed now). A clock that moved
    /// backwards counts as "just failed", so changing the time does not skip the wait.
    public func remainingWait(now: Date = Date()) -> TimeInterval {
        let state = load()
        guard let last = state.lastFailure else { return 0 }
        let delay = Self.delay(afterFailures: state.failures)
        guard now >= last else { return delay }
        return max(0, last.addingTimeInterval(delay).timeIntervalSince(now))
    }

    public func recordFailure(now: Date = Date()) {
        var state = load()
        state.failures += 1
        state.lastFailure = now
        save(state)
    }

    public func recordSuccess() {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Throws `tooManyAttempts` while waiting; otherwise runs `attempt`, counting a wrong
    /// password or client key as a failure and resetting the counter on success.
    public func guarded<T>(now: Date = Date(), _ attempt: () throws -> T) throws -> T {
        let wait = remainingWait(now: now)
        guard wait <= 0 else { throw VaultError.tooManyAttempts(Int(wait.rounded(.up))) }
        do {
            let result = try attempt()
            recordSuccess()
            return result
        } catch VaultError.invalidCredentials {
            recordFailure(now: now)
            throw VaultError.invalidCredentials
        }
    }

    private func load() -> State {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(State.self, from: data) else { return State() }
        return state
    }

    private func save(_ state: State) {
        // Best effort: failing to persist the counter must not block unlocking.
        try? Vault.createDirectory(url.deletingLastPathComponent())
        if let data = try? JSONEncoder().encode(state) { try? Vault.write(data, to: url) }
    }
}
