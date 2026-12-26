import AppKit
import DeskJanitorCore
import Foundation
import Observation

@MainActor
@Observable
final class JanitorViewModel {
    var config: AppConfig
    var history: [ActionRecord]
    var dryRunPreview: [PlannedAction]?
    var errorBanner: String?
    var fdaBlockedTrashPath: String?
    var hasFullDiskAccess: Bool
    var lastSweepDate: Date?

    private let store: PersistenceStore
    private let engine: JanitorEngine
    private var watcher: FolderWatcher?
    private var watcherSuppressedKeys: Set<String> = []
    private var lastWatcherSignature: (folders: [String], isPaused: Bool, interval: Int)?

    init(store: PersistenceStore = PersistenceStore()) {
        self.store = store
        self.engine = JanitorEngine(store: store)
        var initialError: String?
        do {
            self.config = try store.loadConfig()
        } catch {
            self.config = AppConfig.defaultConfig()
            initialError = "Could not load config.json (\(error.localizedDescription)). Started paused with defaults; fix config.json or edit rules to overwrite."
        }
        do {
            self.history = try store.loadHistory()
        } catch {
            self.history = []
            if initialError == nil {
                initialError = "Could not load history.json (\(error.localizedDescription))."
            }
        }
        self.hasFullDiskAccess = PermissionsHelper.hasFullDiskAccess()
        self.errorBanner = initialError

        self.watcher = FolderWatcher(debounceSeconds: 2.0) { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleWatcherTrigger()
            }
        }
        syncWatcherState()
    }

    var latestAppliedBatchId: UUID? {
        guard let latest = history.first, latest.status == .applied else { return nil }
        let appliedInBatch = history.filter { $0.batchId == latest.batchId && $0.status == .applied }
        return appliedInBatch.count > 1 ? latest.batchId : nil
    }

    var latestAppliedBatchCount: Int {
        guard let batchId = latestAppliedBatchId else { return 0 }
        return history.filter { $0.batchId == batchId && $0.status == .applied }.count
    }

    func togglePaused() {
        config.isPaused.toggle()
        saveConfig()
        syncWatcherState()
    }

    func runDryRun() {
        clearError()
        dryRunPreview = engine.dryRun(config: config)
    }

    func executeDryRun() {
        guard let planned = dryRunPreview else { return }
        clearError()
        watcherSuppressedKeys.removeAll()
        let result = engine.execute(planned: planned)
        dryRunPreview = nil
        handleExecutionResult(result)
    }

    func dismissDryRun() {
        dryRunPreview = nil
    }

    func runNow() {
        clearError()
        dryRunPreview = nil
        watcherSuppressedKeys.removeAll()
        let result = engine.runSweep(config: config)
        handleExecutionResult(result)
    }

    func undo(record: ActionRecord) {
        clearError()
        switch engine.undo(recordId: record.id) {
        case .success(let updated):
            let key = "\(updated.ruleId.uuidString)|\(URL(fileURLWithPath: updated.sourcePath).standardizedFileURL.path)"
            watcherSuppressedKeys.insert(key)
            reloadHistory()
        case .failure(let error):
            handleUndoError(error)
        }
    }

    func undoLastRun() {
        guard let batchId = latestAppliedBatchId else { return }
        clearError()
        let result = engine.undoBatch(batchId: batchId)
        for updated in result.undone {
            let key = "\(updated.ruleId.uuidString)|\(URL(fileURLWithPath: updated.sourcePath).standardizedFileURL.path)"
            watcherSuppressedKeys.insert(key)
        }
        reloadHistory()
        if let firstFailure = result.failures.first {
            handleUndoError(firstFailure.1)
        }
    }

    func saveConfig() {
        watcherSuppressedKeys.removeAll()
        do {
            try store.saveConfig(config)
        } catch {
            errorBanner = "Failed to save config: \(error.localizedDescription)"
        }
        syncWatcherState()
    }

    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Watch Folder"
        if panel.runModal() == .OK, let url = panel.url {
            if !config.watchedFolders.contains(url.path) {
                config.watchedFolders.append(url.path)
                saveConfig()
            }
        }
    }

    func removeFolder(path: String) {
        config.watchedFolders.removeAll { $0 == path }
        saveConfig()
    }

    func addRule() {
        config.rules.append(UserRule(text: "Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}", isEnabled: true))
        saveConfig()
    }

    func deleteRule(id: UUID) {
        config.rules.removeAll { $0.id == id }
        saveConfig()
    }

    func moveRule(id: UUID, offset: Int) {
        guard let idx = config.rules.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + offset
        guard config.rules.indices.contains(target) else { return }
        let item = config.rules.remove(at: idx)
        config.rules.insert(item, at: target)
        saveConfig()
    }

    func refreshFDAStatus() {
        hasFullDiskAccess = PermissionsHelper.hasFullDiskAccess()
        if hasFullDiskAccess {
            fdaBlockedTrashPath = nil
        }
    }

    func openFullDiskAccessSettings() {
        PermissionsHelper.openFullDiskAccessSettings()
    }

    func revealBlockedTrashItem() {
        guard let path = fdaBlockedTrashPath else { return }
        PermissionsHelper.revealInFinder(path: path)
    }

    func revealConfigInFinder() {
        if !FileManager.default.fileExists(atPath: store.configURL.path) {
            try? store.saveConfig(config)
        }
        PermissionsHelper.revealInFinder(path: store.configURL.path)
    }

    func clearError() {
        errorBanner = nil
        fdaBlockedTrashPath = nil
    }

    // MARK: - Private

    private func handleWatcherTrigger() {
        guard !config.isPaused else { return }
        let result = engine.runSweep(config: config, suppressedKeys: watcherSuppressedKeys)
        handleExecutionResult(result)
    }

    private func handleExecutionResult(_ result: ExecutionResult) {
        lastSweepDate = Date()
        if !result.applied.isEmpty {
            reloadHistory()
        }
        if let firstError = result.errors.first {
            let extra = result.errors.count > 1 ? " (+\(result.errors.count - 1) more)" : ""
            errorBanner = "\(URL(fileURLWithPath: firstError.sourcePath).lastPathComponent): \(firstError.message)\(extra)"
        }
    }

    private func handleUndoError(_ error: UndoError) {
        errorBanner = error.localizedDescription
        if case .fullDiskAccessRequired(let trashPath) = error {
            fdaBlockedTrashPath = trashPath
            hasFullDiskAccess = false
        }
    }

    private func reloadHistory() {
        history = (try? store.loadHistory()) ?? []
    }

    private func syncWatcherState() {
        guard let watcher else { return }
        let signature = (folders: config.watchedFolders, isPaused: config.isPaused, interval: config.sweepIntervalMinutes)
        if let last = lastWatcherSignature,
           last.folders == signature.folders,
           last.isPaused == signature.isPaused,
           last.interval == signature.interval {
            return
        }
        lastWatcherSignature = signature

        if config.isPaused {
            watcher.stop()
        } else {
            let urls = config.watchedFolders.map { path -> URL in
                let expanded = (path as NSString).expandingTildeInPath
                return URL(fileURLWithPath: expanded, isDirectory: true)
            }
            watcher.start(folders: urls, sweepIntervalMinutes: config.sweepIntervalMinutes)
        }
    }
}
