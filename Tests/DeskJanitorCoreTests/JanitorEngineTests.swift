import Darwin
import Foundation
import Testing
@testable import DeskJanitorCore

@Suite("JanitorEngineTests")
struct JanitorEngineTests {
    private func makeTempDir() throws -> URL {
        let raw = FileManager.default.temporaryDirectory
            .appendingPathComponent("dj-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        if let resolved = realpath(raw.path, nil) {
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        }
        return raw
    }

    private func createAgedFile(at url: URL, contents: String = "data", ageSeconds: TimeInterval) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        let date = Date().addingTimeInterval(-ageSeconds)
        try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
    }

    @Test func dryRunDoesNotMoveFilesAndSkipsUnparseableRules() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let desktop = root.appendingPathComponent("Desktop")
        let shot = desktop.appendingPathComponent("Screenshot 2026-12-24 at 9.42.28 PM.png")
        try createAgedFile(at: shot, ageSeconds: 2 * 86_400)

        let store = PersistenceStore(baseDirectory: root.appendingPathComponent("Store"))
        let engine = JanitorEngine(store: store, homeDirectory: root.path)
        let config = AppConfig(
            watchedFolders: [desktop.path],
            rules: [
                UserRule(text: "Organize everything magically"),
                UserRule(text: "Move screenshots older than 1 day to ~/Pictures/Screenshots")
            ],
            isPaused: false,
            sweepIntervalMinutes: 15
        )

        let planned = engine.dryRun(config: config)
        #expect(planned.count == 1)
        #expect(planned[0].sourcePath == shot.path)
        #expect(planned[0].destinationPath == root.appendingPathComponent("Pictures/Screenshots/Screenshot 2026-12-24 at 9.42.28 PM.png").path)
        #expect(FileManager.default.fileExists(atPath: shot.path))
    }

    @Test func executeMoveWithConflictAppendsSuffixAndUndoRestoresOriginal() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let downloads = root.appendingPathComponent("Downloads")
        let src = downloads.appendingPathComponent("report.pdf")
        try createAgedFile(at: src, contents: "new-pdf", ageSeconds: 5 * 86_400)

        let existingDest = root.appendingPathComponent("Documents/PDFs/report.pdf")
        try createAgedFile(at: existingDest, contents: "old-pdf", ageSeconds: 10 * 86_400)

        let store = PersistenceStore(baseDirectory: root.appendingPathComponent("Store"))
        let engine = JanitorEngine(store: store, homeDirectory: root.path)
        let config = AppConfig(
            watchedFolders: [downloads.path],
            rules: [UserRule(text: "Move PDFs older than 3 days to ~/Documents/PDFs")],
            isPaused: false,
            sweepIntervalMinutes: 15
        )

        let result = engine.runSweep(config: config)
        #expect(result.errors.isEmpty)
        #expect(result.applied.count == 1)

        let expectedDest = root.appendingPathComponent("Documents/PDFs/report-2.pdf").path
        #expect(result.applied[0].destinationPath == expectedDest)
        #expect(!FileManager.default.fileExists(atPath: src.path))
        #expect(FileManager.default.fileExists(atPath: expectedDest))
        #expect(try String(contentsOf: existingDest, encoding: .utf8) == "old-pdf")

        let undoResult = engine.undo(recordId: result.applied[0].id)
        switch undoResult {
        case .success(let updated):
            #expect(updated.status == .undone)
        case .failure(let error):
            Issue.record("Unexpected undo failure: \(error)")
        }

        #expect(FileManager.default.fileExists(atPath: src.path))
        #expect(!FileManager.default.fileExists(atPath: expectedDest))
        #expect(try String(contentsOf: src, encoding: .utf8) == "new-pdf")
    }

    @Test func inPlaceRenameDoesNotLoopOnSecondSweepAndReenablesAfterUndo() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let desktop = root.appendingPathComponent("Desktop")
        let shot = desktop.appendingPathComponent("Screenshot 2026-12-24 at 9.42.28 PM.png")
        try createAgedFile(at: shot, ageSeconds: 120)

        let store = PersistenceStore(baseDirectory: root.appendingPathComponent("Store"))
        let engine = JanitorEngine(store: store, homeDirectory: root.path)
        let rule = UserRule(text: "Rename screenshots to work-{name}.{ext}")
        let config = AppConfig(
            watchedFolders: [desktop.path],
            rules: [rule],
            isPaused: false,
            sweepIntervalMinutes: 15
        )

        // First sweep renames once
        let run1 = engine.runSweep(config: config)
        #expect(run1.applied.count == 1)
        let renamedURL = URL(fileURLWithPath: run1.applied[0].destinationPath)
        #expect(renamedURL.lastPathComponent == "work-Screenshot 2026-12-24 at 9.42.28 PM.png")

        // Ensure xattr is stamped and file is old enough for settle guard
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-120)], ofItemAtPath: renamedURL.path)

        // Second sweep must be a no-op (no loop!)
        let run2 = engine.runSweep(config: config)
        #expect(run2.applied.isEmpty)

        // Undo restores original name and clears rule stamp
        let undoRes = engine.undo(recordId: run1.applied[0].id)
        if case .failure(let err) = undoRes {
            Issue.record("Undo failed: \(err)")
        }
        #expect(FileManager.default.fileExists(atPath: shot.path))
        #expect(ExtendedAttributes.appliedRuleIDs(at: shot).isEmpty)

        // Third sweep re-matches because Undo cleared the applied-rule stamp
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-120)], ofItemAtPath: shot.path)
        let run3 = engine.runSweep(config: config)
        #expect(run3.applied.count == 1)
    }

    @Test func undoRefusesToOverwriteOccupiedSource() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let desktop = root.appendingPathComponent("Desktop")
        let shot = desktop.appendingPathComponent("Screenshot 2026-12-24 at 9.42.28 PM.png")
        try createAgedFile(at: shot, contents: "original", ageSeconds: 2 * 86_400)

        let store = PersistenceStore(baseDirectory: root.appendingPathComponent("Store"))
        let engine = JanitorEngine(store: store, homeDirectory: root.path)
        let config = AppConfig(
            watchedFolders: [desktop.path],
            rules: [UserRule(text: "Move screenshots older than 1 day to ~/Pictures/Screenshots")],
            isPaused: false,
            sweepIntervalMinutes: 15
        )

        let run = engine.runSweep(config: config)
        #expect(run.applied.count == 1)

        // Create a brand new file at the original path
        try createAgedFile(at: shot, contents: "replacement", ageSeconds: 10)

        let undoRes = engine.undo(recordId: run.applied[0].id)
        #expect(undoRes == .failure(.sourceOccupied(shot.path)))
        #expect(try String(contentsOf: shot, encoding: .utf8) == "replacement")
        #expect(FileManager.default.fileExists(atPath: run.applied[0].destinationPath))
    }

    @Test func trashUndoHandlesEPERMAsFullDiskAccessRequiredAndMissingAsDestinationMissing() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = PersistenceStore(baseDirectory: root.appendingPathComponent("Store"))
        let trashPath = "/Users/tester/.Trash/old-installer.dmg"
        let sourcePath = "/Users/tester/Downloads/old-installer.dmg"
        let record = ActionRecord(
            id: UUID(),
            batchId: UUID(),
            timestamp: Date(),
            ruleId: UUID(),
            ruleSummary: "Installers → Trash",
            actionType: .trash,
            sourcePath: sourcePath,
            destinationPath: trashPath,
            status: .applied
        )
        try store.saveHistory([record])

        let epermOps = MockFileOperations(
            existingPaths: [trashPath],
            moveError: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        )
        let engine1 = JanitorEngine(store: store, fileOps: epermOps, homeDirectory: root.path)
        let res1 = engine1.undo(recordId: record.id)
        #expect(res1 == .failure(.fullDiskAccessRequired(trashPath: trashPath)))
        #expect(try store.loadHistory().first?.status == .applied)

        let missingOps = MockFileOperations(existingPaths: [], moveError: nil)
        let engine2 = JanitorEngine(store: store, fileOps: missingOps, homeDirectory: root.path)
        let res2 = engine2.undo(recordId: record.id)
        #expect(res2 == .failure(.destinationMissing(trashPath)))
    }

    @Test func undoBatchReversesAllAppliedRecordsInBatch() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let desktop = root.appendingPathComponent("Desktop")
        let s1 = desktop.appendingPathComponent("Screenshot 2026-12-24 at 1.00.00 PM.png")
        let s2 = desktop.appendingPathComponent("Screenshot 2026-12-24 at 2.00.00 PM.png")
        try createAgedFile(at: s1, ageSeconds: 2 * 86_400)
        try createAgedFile(at: s2, ageSeconds: 2 * 86_400)

        let store = PersistenceStore(baseDirectory: root.appendingPathComponent("Store"))
        let engine = JanitorEngine(store: store, homeDirectory: root.path)
        let config = AppConfig(
            watchedFolders: [desktop.path],
            rules: [UserRule(text: "Move screenshots older than 1 day to ~/Pictures/Screenshots")],
            isPaused: false,
            sweepIntervalMinutes: 15
        )

        let run = engine.runSweep(config: config)
        #expect(run.applied.count == 2)

        let batchUndo = engine.undoBatch(batchId: run.batchId)
        #expect(batchUndo.undone.count == 2)
        #expect(batchUndo.failures.isEmpty)
        #expect(FileManager.default.fileExists(atPath: s1.path))
        #expect(FileManager.default.fileExists(atPath: s2.path))
    }

    @Test func trashUndoMapsPermissionDeniedExistenceProbeToFullDiskAccessRequired() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = PersistenceStore(baseDirectory: root.appendingPathComponent("Store"))
        let trashPath = "/Users/tester/.Trash/locked.dmg"
        let record = ActionRecord(
            id: UUID(),
            batchId: UUID(),
            timestamp: Date(),
            ruleId: UUID(),
            ruleSummary: "Installers → Trash",
            actionType: .trash,
            sourcePath: "/Users/tester/Downloads/locked.dmg",
            destinationPath: trashPath,
            status: .applied
        )
        try store.saveHistory([record])

        let deniedOps = MockFileOperations(
            existingPaths: [],
            permissionDeniedPaths: [trashPath],
            moveError: nil
        )
        let engine = JanitorEngine(store: store, fileOps: deniedOps, homeDirectory: root.path)
        let res = engine.undo(recordId: record.id)
        #expect(res == .failure(.fullDiskAccessRequired(trashPath: trashPath)))
    }

    @Test func executeDoesNotClobberCorruptedHistoryAndSurfacesError() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = PersistenceStore(baseDirectory: root.appendingPathComponent("Store"))
        try FileManager.default.createDirectory(at: store.baseDirectory, withIntermediateDirectories: true)
        let corrupted = "{ not valid json"
        try Data(corrupted.utf8).write(to: store.historyURL)

        let desktop = root.appendingPathComponent("Desktop")
        let shot = desktop.appendingPathComponent("Screenshot 2026-12-24 at 1.00.00 PM.png")
        try createAgedFile(at: shot, ageSeconds: 2 * 86_400)

        let engine = JanitorEngine(store: store, homeDirectory: root.path)
        let config = AppConfig(
            watchedFolders: [desktop.path],
            rules: [UserRule(text: "Move screenshots older than 1 day to ~/Pictures/Screenshots")],
            isPaused: false,
            sweepIntervalMinutes: 15
        )
        let result = engine.runSweep(config: config)
        #expect(!result.errors.isEmpty)
        #expect(try String(contentsOf: store.historyURL, encoding: .utf8) == corrupted)
    }

    @Test func nonTrashXattrStampFailureIsReportedAsError() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = PersistenceStore(baseDirectory: root.appendingPathComponent("Store"))
        let src = root.appendingPathComponent("Desktop/Screenshot 2026-12-24 at 1.00.00 PM.png")
        let dst = root.appendingPathComponent("Desktop/work-Screenshot 2026-12-24 at 1.00.00 PM.png")
        let ops = MockFileOperations(
            existingPaths: [src.path],
            moveError: nil,
            xattrError: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTSUP))
        )
        let engine = JanitorEngine(store: store, fileOps: ops, homeDirectory: root.path)
        let planned = [PlannedAction(
            ruleId: UUID(),
            ruleSummary: "Screenshots → rename",
            actionType: .rename,
            sourcePath: src.path,
            destinationPath: dst.path
        )]
        let result = engine.execute(planned: planned)
        #expect(result.errors.count == 1)
    }

    @Test func suppressedKeysPreventWatcherSweepFromReapplyingAfterUndo() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let desktop = root.appendingPathComponent("Desktop")
        let shot = desktop.appendingPathComponent("Screenshot 2026-12-24 at 1.00.00 PM.png")
        try createAgedFile(at: shot, ageSeconds: 2 * 86_400)

        let store = PersistenceStore(baseDirectory: root.appendingPathComponent("Store"))
        let engine = JanitorEngine(store: store, homeDirectory: root.path)
        let rule = UserRule(text: "Move screenshots older than 1 day to ~/Pictures/Screenshots")
        let config = AppConfig(watchedFolders: [desktop.path], rules: [rule], isPaused: false, sweepIntervalMinutes: 15)

        let run1 = engine.runSweep(config: config)
        #expect(run1.applied.count == 1)
        _ = engine.undo(recordId: run1.applied[0].id)

        let suppressionKey = "\(rule.id.uuidString)|\(shot.standardizedFileURL.path)"
        let watcherSweep = engine.runSweep(config: config, suppressedKeys: [suppressionKey])
        #expect(watcherSweep.applied.isEmpty)
        #expect(FileManager.default.fileExists(atPath: shot.path))
    }
}

private struct MockFileOperations: FileOperations {
    let existingPaths: Set<String>
    var permissionDeniedPaths: Set<String> = []
    let moveError: Error?
    var xattrError: Error? = nil

    func listFiles(in folderURL: URL) throws -> [FileMetadata] { [] }
    func fileExists(at url: URL) -> Bool { existingPaths.contains(url.path) }
    func fileExistence(at url: URL) -> FileExistence {
        if permissionDeniedPaths.contains(url.path) { return .permissionDenied }
        return existingPaths.contains(url.path) ? .exists : .missing
    }
    func createDirectoryIfNeeded(at url: URL) throws {}
    func moveItem(at src: URL, to dst: URL) throws {
        if let moveError { throw moveError }
    }
    func trashItem(at src: URL) throws -> URL { src }
    func addAppliedRuleID(_ id: UUID, at url: URL) throws {
        if let xattrError { throw xattrError }
    }
    func removeAppliedRuleID(_ id: UUID, at url: URL) throws {}
}
