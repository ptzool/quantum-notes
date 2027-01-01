import Combine
import Foundation
import QuantumNotesCore

/// Runs `ai` blocks of a note against a local Ollama server and writes the answer below the block.
/// Off by default. Only the current note is sent, and only to the configured server.
@MainActor
final class AIAssistant: ObservableObject {
    struct Run: Equatable {
        let noteID: UUID
        let blockIndex: Int
    }

    private enum Keys {
        static let enabled = "ai.enabled"
        static let host = "ai.host"
        static let model = "ai.model"
        static let allowRemote = "ai.allowRemote"
        static let contextLength = "ai.contextLength"
    }

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Keys.enabled)
            if !enabled { stop() }
        }
    }
    @Published var host: String {
        didSet { UserDefaults.standard.set(host, forKey: Keys.host) }
    }
    @Published var model: String {
        didSet { UserDefaults.standard.set(model, forKey: Keys.model) }
    }
    @Published var allowRemote: Bool {
        didSet { UserDefaults.standard.set(allowRemote, forKey: Keys.allowRemote) }
    }
    @Published var contextLength: Int {
        didSet { UserDefaults.standard.set(contextLength, forKey: Keys.contextLength) }
    }

    @Published private(set) var run: Run?
    @Published private(set) var models: [String] = []
    @Published private(set) var modelsError: String?
    @Published private(set) var isLoadingModels = false

    private weak var app: AppState?
    private var task: Task<Void, Never>?
    private var phaseObserver: AnyCancellable?

    init() {
        let defaults = UserDefaults.standard
        enabled = defaults.bool(forKey: Keys.enabled)
        host = defaults.string(forKey: Keys.host) ?? OllamaConfig.defaultHost
        model = defaults.string(forKey: Keys.model) ?? ""
        allowRemote = defaults.bool(forKey: Keys.allowRemote)
        let stored = defaults.integer(forKey: Keys.contextLength)
        contextLength = OllamaConfig.contextLengths.contains(stored) ? stored : 8192
    }

    /// Connects the assistant to the app's notes. Locking the vault stops a running request.
    func attach(_ app: AppState) {
        guard self.app == nil else { return }
        self.app = app
        phaseObserver = app.$phase.sink { [weak self] phase in
            if phase != .unlocked { self?.stop() }
        }
    }

    var config: OllamaConfig {
        OllamaConfig(host: host, model: model, allowRemote: allowRemote, contextLength: contextLength)
    }

    func isRunning(noteID: UUID, blockIndex: Int) -> Bool {
        run == Run(noteID: noteID, blockIndex: blockIndex)
    }

    // MARK: - Models

    func refreshModels() {
        isLoadingModels = true
        modelsError = nil
        Task {
            defer { isLoadingModels = false }
            do {
                models = try await OllamaClient(config: config).models()
                if model.isEmpty, let first = models.first { model = first }
            } catch {
                models = []
                modelsError = error.localizedDescription
            }
        }
    }

    // MARK: - Running a block

    func stop() { task?.cancel() }

    func start(noteID: UUID, blockIndex: Int) {
        guard let app, run == nil else { return }
        guard enabled else {
            app.errorMessage = L10n.tr("Az AI funkció ki van kapcsolva. Kapcsold be a Beállítások › AI részen.")
            return
        }
        let body = app.editorBody(of: noteID)
        guard let block = AIBlocks.blocks(in: body).first(where: { $0.index == blockIndex }), let note = app.notes[noteID], !note.isTrashed else { return }
        guard !block.prompt.isEmpty else {
            app.errorMessage = L10n.tr("Az ai blokk üres. Írd bele, mit csináljon a modell.")
            return
        }
        let client: OllamaClient
        do {
            client = try OllamaClient(config: config)
            guard !model.isEmpty else { throw OllamaError.noModel }
        } catch {
            app.errorMessage = error.localizedDescription
            return
        }
        let message = AIPrompt.userMessage(
            title: note.displayTitle, context: AIBlocks.contextText(of: body),
            instruction: block.prompt, contextLength: contextLength)
        let target = Run(noteID: noteID, blockIndex: blockIndex)
        run = target
        task = Task { await perform(target, prompt: block.prompt, message: message, client: client) }
    }

    private func perform(_ target: Run, prompt: String, message: String, client: OllamaClient) async {
        defer { run = nil; task = nil }
        var text = ""
        // The old result stays until the first piece of the new one arrives, so a failed request loses nothing.
        var lastWrite = ContinuousClock.now.advanced(by: .seconds(-1))
        do {
            for try await piece in client.chat(system: AIPrompt.system, user: message) {
                text += piece
                guard lastWrite.duration(to: .now) > .milliseconds(120) else { continue }
                guard write(text, for: target, prompt: prompt) else { return }
                lastWrite = .now
            }
        } catch {
            finish(text, target, prompt)
            if !(error is CancellationError) { app?.errorMessage = error.localizedDescription }
            return
        }
        finish(text, target, prompt)
    }

    /// Writes what has arrived, after the end of the answer, a stop, or an error.
    private func finish(_ text: String, _ target: Run, _ prompt: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { _ = write(trimmed, for: target, prompt: prompt) }
    }

    /// Puts `text` into the result area below the block. False when the block is gone or was edited,
    /// so the answer never lands in the wrong place.
    private func write(_ text: String, for target: Run, prompt: String) -> Bool {
        guard let app, let note = app.notes[target.noteID], !note.isTrashed else { return false }
        let body = app.editorBody(of: target.noteID)
        guard let block = AIBlocks.blocks(in: body).first(where: { $0.index == target.blockIndex }), block.prompt == prompt else { return false }
        let updated = AIBlocks.replacingResult(of: block, with: AIBlocks.sanitize(text), in: body)
        app.updateNote(target.noteID) { $0.body = updated }
        return true
    }
}
