import Darwin
import Foundation

public enum FileExistence: Equatable, Sendable {
    case exists
    case missing
    case permissionDenied
}

public protocol FileOperations: Sendable {
    func listFiles(in folderURL: URL) throws -> [FileMetadata]
    func fileExists(at url: URL) -> Bool
    func fileExistence(at url: URL) -> FileExistence
    func createDirectoryIfNeeded(at url: URL) throws
    func moveItem(at src: URL, to dst: URL) throws
    func trashItem(at src: URL) throws -> URL
    func addAppliedRuleID(_ id: UUID, at url: URL) throws
    func removeAppliedRuleID(_ id: UUID, at url: URL) throws
}

public struct LiveFileOperations: FileOperations {
    public init() {}

    public func listFiles(in folderURL: URL) throws -> [FileMetadata] {
        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isHiddenKey,
            .creationDateKey,
            .contentModificationDateKey
        ]
        let urls = try FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: keys,
            options: [.skipsSubdirectoryDescendants]
        )

        return urls.compactMap { url -> FileMetadata? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            guard let modDate = values.contentModificationDate else { return nil }
            let isDir = values.isDirectory ?? false
            let isHidden = values.isHidden ?? url.lastPathComponent.hasPrefix(".")
            let createDate = values.creationDate ?? modDate
            let isShot = ExtendedAttributes.hasAttribute(ExtendedAttributes.screenCaptureKey, at: url)
            let applied = ExtendedAttributes.appliedRuleIDs(at: url)
            return FileMetadata(
                url: url,
                watchedFolderURL: folderURL,
                isDirectory: isDir,
                isHidden: isHidden,
                creationDate: createDate,
                modificationDate: modDate,
                isScreenCaptureXattr: isShot,
                appliedRuleIDs: applied
            )
        }
    }

    public func fileExists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    public func fileExistence(at url: URL) -> FileExistence {
        var st = stat()
        if lstat(url.path, &st) == 0 {
            return .exists
        }
        if errno == EPERM || errno == EACCES {
            return .permissionDenied
        }
        return .missing
    }

    public func createDirectoryIfNeeded(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func moveItem(at src: URL, to dst: URL) throws {
        try FileManager.default.moveItem(at: src, to: dst)
    }

    public func trashItem(at src: URL) throws -> URL {
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: src, resultingItemURL: &resultingURL)
        guard let trashed = resultingURL as URL? else {
            throw NSError(
                domain: "DeskJanitor",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "macOS did not return a Trash destination URL."]
            )
        }
        return trashed
    }

    public func addAppliedRuleID(_ id: UUID, at url: URL) throws {
        try ExtendedAttributes.addAppliedRuleID(id, at: url)
    }

    public func removeAppliedRuleID(_ id: UUID, at url: URL) throws {
        try ExtendedAttributes.removeAppliedRuleID(id, at: url)
    }
}

public final class JanitorEngine: Sendable {
    private let store: PersistenceStore
    private let fileOps: any FileOperations
    private let homeDirectory: String

    public init(
        store: PersistenceStore,
        fileOps: any FileOperations = LiveFileOperations(),
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.store = store
        self.fileOps = fileOps
        self.homeDirectory = homeDirectory
    }

    public func dryRun(
        config: AppConfig,
        now: Date = Date(),
        suppressedKeys: Set<String> = []
    ) -> [PlannedAction] {
        let compiledRules: [(id: UUID, spec: RuleSpec)] = config.rules.compactMap { rule in
            guard rule.isEnabled else { return nil }
            guard case .success(let spec) = RuleParser.parse(rule.text) else { return nil }
            return (rule.id, spec)
        }
        guard !compiledRules.isEmpty else { return [] }

        var planned: [PlannedAction] = []
        var reservedDestinations: Set<String> = []

        for folderPath in config.watchedFolders {
            let expandedFolder = expandTilde(folderPath)
            let folderURL = URL(fileURLWithPath: expandedFolder, isDirectory: true)
            guard let files = try? fileOps.listFiles(in: folderURL) else { continue }

            let sortedFiles = files.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
            for file in sortedFiles {
                guard FileMatcher.isEligible(file, now: now) else { continue }

                for (ruleId, spec) in compiledRules {
                    let suppressionKey = "\(ruleId.uuidString)|\(file.url.standardizedFileURL.path)"
                    if suppressedKeys.contains(suppressionKey) {
                        continue
                    }
                    guard FileMatcher.matches(file: file, ruleId: ruleId, spec: spec, now: now) else {
                        continue
                    }

                    guard let targetURL = computeTargetURL(for: file, action: spec.action) else {
                        // Trash action has no predetermined final path until macOS Trash returns resultingItemURL
                        planned.append(PlannedAction(
                            ruleId: ruleId,
                            ruleSummary: spec.summary,
                            actionType: .trash,
                            sourcePath: file.url.path,
                            destinationPath: nil
                        ))
                        break
                    }

                    // Treat source == destination as a no-op before conflict resolution
                    if targetURL.standardizedFileURL.path == file.url.standardizedFileURL.path {
                        break
                    }

                    let resolved = ConflictResolver.resolveUniqueDestination(for: targetURL) { candidate in
                        fileOps.fileExists(at: candidate) || reservedDestinations.contains(candidate.standardizedFileURL.path)
                    }
                    reservedDestinations.insert(resolved.standardizedFileURL.path)

                    planned.append(PlannedAction(
                        ruleId: ruleId,
                        ruleSummary: spec.summary,
                        actionType: spec.action.actionType,
                        sourcePath: file.url.path,
                        destinationPath: resolved.path
                    ))
                    break
                }
            }
        }

        return planned
    }

    public func execute(planned: [PlannedAction], now: Date = Date()) -> ExecutionResult {
        let batchId = UUID()
        guard !planned.isEmpty else {
            return ExecutionResult(batchId: batchId, applied: [], errors: [])
        }

        var applied: [ActionRecord] = []
        var errors: [ActionFailure] = []

        for item in planned {
            let srcURL = URL(fileURLWithPath: item.sourcePath)
            guard fileOps.fileExists(at: srcURL) else {
                errors.append(ActionFailure(sourcePath: item.sourcePath, message: "Source file no longer exists."))
                continue
            }

            do {
                let finalDestURL: URL
                if item.actionType == .trash {
                    finalDestURL = try fileOps.trashItem(at: srcURL)
                } else {
                    guard let destPath = item.destinationPath else {
                        errors.append(ActionFailure(sourcePath: item.sourcePath, message: "Missing destination path."))
                        continue
                    }
                    let rawDestURL = URL(fileURLWithPath: destPath)
                    if rawDestURL.standardizedFileURL.path == srcURL.standardizedFileURL.path {
                        continue
                    }
                    let uniqueDestURL = ConflictResolver.resolveUniqueDestination(for: rawDestURL) { candidate in
                        fileOps.fileExists(at: candidate)
                    }
                    try fileOps.createDirectoryIfNeeded(at: uniqueDestURL.deletingLastPathComponent())
                    try fileOps.moveItem(at: srcURL, to: uniqueDestURL)
                    finalDestURL = uniqueDestURL
                }

                // Stamp rule UUID on resulting file to prevent re-match loops (best-effort only for Trash)
                if item.actionType == .trash {
                    try? fileOps.addAppliedRuleID(item.ruleId, at: finalDestURL)
                } else {
                    do {
                        try fileOps.addAppliedRuleID(item.ruleId, at: finalDestURL)
                    } catch {
                        errors.append(ActionFailure(
                            sourcePath: finalDestURL.path,
                            message: "File moved, but failed to stamp loop-prevention attribute: \(error.localizedDescription)"
                        ))
                    }
                }

                let record = ActionRecord(
                    batchId: batchId,
                    timestamp: now,
                    ruleId: item.ruleId,
                    ruleSummary: item.ruleSummary,
                    actionType: item.actionType,
                    sourcePath: item.sourcePath,
                    destinationPath: finalDestURL.path,
                    status: .applied
                )
                applied.append(record)
            } catch {
                errors.append(ActionFailure(sourcePath: item.sourcePath, message: error.localizedDescription))
            }
        }

        if !applied.isEmpty {
            do {
                var existing = try store.loadHistory()
                existing.insert(contentsOf: applied, at: 0)
                try store.saveHistory(existing)
            } catch {
                errors.append(ActionFailure(
                    sourcePath: store.historyURL.path,
                    message: "Actions completed, but failed to update history log: \(error.localizedDescription)"
                ))
            }
        }

        return ExecutionResult(batchId: batchId, applied: applied, errors: errors)
    }

    public func runSweep(
        config: AppConfig,
        now: Date = Date(),
        suppressedKeys: Set<String> = []
    ) -> ExecutionResult {
        let planned = dryRun(config: config, now: now, suppressedKeys: suppressedKeys)
        return execute(planned: planned, now: now)
    }

    public func undo(recordId: UUID) -> Result<ActionRecord, UndoError> {
        var history: [ActionRecord]
        do {
            history = try store.loadHistory()
        } catch {
            return .failure(.ioFailure(error.localizedDescription))
        }

        guard let index = history.firstIndex(where: { $0.id == recordId }) else {
            return .failure(.recordNotFound)
        }

        let record = history[index]
        guard record.status == .applied else {
            return .failure(.alreadyUndone)
        }

        let destURL = URL(fileURLWithPath: record.destinationPath)
        let srcURL = URL(fileURLWithPath: record.sourcePath)

        switch fileOps.fileExistence(at: destURL) {
        case .exists:
            break
        case .permissionDenied:
            if record.actionType == .trash {
                return .failure(.fullDiskAccessRequired(trashPath: record.destinationPath))
            }
            return .failure(.ioFailure("Permission denied accessing \(record.destinationPath)."))
        case .missing:
            return .failure(.destinationMissing(record.destinationPath))
        }

        guard !fileOps.fileExists(at: srcURL) else {
            return .failure(.sourceOccupied(record.sourcePath))
        }

        do {
            try fileOps.createDirectoryIfNeeded(at: srcURL.deletingLastPathComponent())
        } catch {
            return .failure(.ioFailure("Could not recreate parent folder: \(error.localizedDescription)"))
        }

        do {
            try fileOps.moveItem(at: destURL, to: srcURL)
        } catch {
            if record.actionType == .trash && isPermissionError(error) {
                return .failure(.fullDiskAccessRequired(trashPath: record.destinationPath))
            }
            return .failure(.ioFailure(error.localizedDescription))
        }

        try? fileOps.removeAppliedRuleID(record.ruleId, at: srcURL)

        history[index].status = .undone
        do {
            try store.saveHistory(history)
        } catch {
            return .failure(.ioFailure("File restored, but failed to update history log: \(error.localizedDescription)"))
        }

        return .success(history[index])
    }

    public func undoBatch(batchId: UUID) -> (undone: [ActionRecord], failures: [(ActionRecord, UndoError)]) {
        guard let history = try? store.loadHistory() else {
            return ([], [])
        }
        let batchRecords = history.filter { $0.batchId == batchId && $0.status == .applied }.reversed()
        var undone: [ActionRecord] = []
        var failures: [(ActionRecord, UndoError)] = []

        for record in batchRecords {
            switch undo(recordId: record.id) {
            case .success(let updated):
                undone.append(updated)
            case .failure(let error):
                failures.append((record, error))
            }
        }
        return (undone, failures)
    }

    // MARK: - Helpers

    private func computeTargetURL(for file: FileMetadata, action: RuleAction) -> URL? {
        switch action {
        case .trash:
            return nil
        case .move(let destination):
            let dirPath = FileMatcher.expandTokens(destination, for: file, homeDirectory: homeDirectory)
            return URL(fileURLWithPath: dirPath, isDirectory: true)
                .appendingPathComponent(file.url.lastPathComponent)
        case .rename(let pattern):
            let newName = sanitizeFilename(FileMatcher.expandTokens(pattern, for: file, homeDirectory: homeDirectory))
            return file.url.deletingLastPathComponent().appendingPathComponent(newName)
        case .moveAndRename(let destination, let pattern):
            let dirPath = FileMatcher.expandTokens(destination, for: file, homeDirectory: homeDirectory)
            let newName = sanitizeFilename(FileMatcher.expandTokens(pattern, for: file, homeDirectory: homeDirectory))
            return URL(fileURLWithPath: dirPath, isDirectory: true).appendingPathComponent(newName)
        }
    }

    private func sanitizeFilename(_ name: String) -> String {
        name.replacingOccurrences(of: "/", with: "-")
    }

    private func expandTilde(_ path: String) -> String {
        if path == "~" { return homeDirectory }
        if path.hasPrefix("~/") {
            let base = homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
            return base + String(path.dropFirst())
        }
        return path
    }

    private func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain && (nsError.code == Int(EPERM) || nsError.code == Int(EACCES)) {
            return true
        }
        if nsError.domain == NSCocoaErrorDomain && (
            nsError.code == NSFileReadNoPermissionError ||
            nsError.code == NSFileWriteNoPermissionError
        ) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionError(underlying)
        }
        return false
    }
}
