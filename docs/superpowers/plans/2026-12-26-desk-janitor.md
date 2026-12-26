# DeskJanitor Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build DeskJanitor, a lean native macOS SwiftUI menu-bar app (SwiftPM, no Xcode required) that watches `~/Desktop` and `~/Downloads`, organizes screenshots, PDFs, and installers using plain-English metadata rules, previews changes with Dry Run, and provides a persistent one-click Undo log including real macOS Trash undo.

**Architecture:** Split into a pure-Swift, unit-tested `DeskJanitorCore` library (models, deterministic plain-English rule parser, xattr/matcher, conflict resolver, atomic JSON persistence, file execution/undo engine, and debounced `DispatchSource` folder watcher) and a thin `DeskJanitorApp` SwiftUI executable (`MenuBarExtra` popover + Rules & Settings window + FDA helper). Packaged as a standalone `DeskJanitor.app` bundle via `scripts/build-app.sh`.

**Tech Stack:** Swift 6.4 (SwiftPM, `swift-tools-version: 6.0`), macOS 14+ target (`MenuBarExtra`, `@Observable`, `SwiftUI`, `AppKit`, `Foundation`, `Darwin` xattr), `XCTest` via `swift test`.

**Spec:** `/Users/ganesh/.gemini/antigravity/scratch/desk-janitor/docs/superpowers/specs/2026-12-24-desk-janitor-design.md`

## Global Constraints

- Runs on macOS 14+ (dev machine: macOS 27.2.1, Swift 6.4.4 Command Line Tools; full Xcode is NOT installed — must build and test with `swift build` and `swift test`).
- Strictly offline: zero network calls, zero telemetry, zero third-party packages.
- Never overwrite an existing file at a destination (forward move/rename or Undo).
- Never permanently delete files (`removeItem` / `unlink`); destructive rules always call `FileManager.default.trashItem(at:resultingItemURL:)`.
- Ignore hidden files (`.` prefix), directories, partial download extensions (`.download`, `.crdownload`, `.part`, `.tmp`), and files modified less than 10 seconds ago.
- App starts **Paused** (`isPaused: true`) on first launch with 3 starter rules; `LSUIElement = true` (menu-bar only, no Dock icon).
- Config stored at `~/Library/Application Support/DeskJanitor/config.json`; undo history stored at `~/Library/Application Support/DeskJanitor/history.json` (capped at 500 records, written atomically).

## Review Focus

1. **Unparseable rule alongside valid rules:** An invalid rule text returns a parse error for inline UI display and is skipped during `dryRun`/`runSweep` without preventing valid rules below it from matching. (Pinned in Task 2 & Task 4)
2. **In-place `Rename` loop prevention:** `Rename screenshots to work-{name}.{ext}` renames once, stamps `com.deskjanitor.applied-rules`, skips re-matching on the next sweep, and re-enables after Undo removes the rule UUID from the xattr. (Pinned in Task 3 & Task 4)
3. **Collision safety on move and Undo:** Forward move resolves collisions by appending `-2`, `-3` before the extension and records the resolved path; Undo refuses to overwrite if `sourcePath` is now occupied and returns `.sourceOccupied` without moving either file. (Pinned in Task 3 & Task 4)
4. **In-progress / fresh file protection:** Hidden files, directories, `.download`/`.crdownload`/`.part`/`.tmp` files, and files modified < 10 seconds ago are skipped even when a rule has no `older than` condition. (Pinned in Task 3)
5. **Trash Undo without Full Disk Access (`EPERM`) or after Trash emptied:** Returns `.fullDiskAccessRequired` on `EPERM` and `.destinationMissing` if the trashed item no longer exists, leaving the record `.applied` so the UI can offer System Settings / "Reveal in Trash". (Pinned in Task 4)

---

## File Structure

- `Package.swift` — SwiftPM manifest defining `DeskJanitorCore` library, `DeskJanitorApp` executable, and `DeskJanitorCoreTests`.
- `Sources/DeskJanitorCore/Models.swift` — Core value types (`FileKind`, `RuleCondition`, `RuleAction`, `RuleSpec`, `UserRule`, `AppConfig`, `PlannedAction`, `ActionRecord`, `ExecutionResult`, `UndoError`).
- `Sources/DeskJanitorCore/PersistenceStore.swift` — Atomic JSON load/save for `config.json` and `history.json` (with 3 starter rules and 500-record cap).
- `Sources/DeskJanitorCore/RuleParser.swift` — Deterministic case-insensitive plain-English parser and `RuleSpec.summary`.
- `Sources/DeskJanitorCore/ExtendedAttributes.swift` — Darwin xattr helpers for `kMDItemIsScreenCapture` and `com.deskjanitor.applied-rules`.
- `Sources/DeskJanitorCore/ConflictResolver.swift` — Unique filename suffix resolver (`-2`, `-3`, ...).
- `Sources/DeskJanitorCore/FileMatcher.swift` — Safety guards, screenshot/kind detection, condition evaluation, and path/filename token expansion.
- `Sources/DeskJanitorCore/JanitorEngine.swift` — `dryRun`, `execute`, `runSweep`, `undo`, `undoBatch`, and injectable `FileOperations` protocol.
- `Sources/DeskJanitorCore/FolderWatcher.swift` — `DispatchSourceFileSystemObject` directory watcher with 2-second debounce + periodic timer sweep.
- `Sources/DeskJanitorApp/PermissionsHelper.swift` — Full Disk Access probe, System Settings deep link, Finder/Trash reveal.
- `Sources/DeskJanitorApp/JanitorViewModel.swift` — `@MainActor @Observable` UI state coordinator.
- `Sources/DeskJanitorApp/MenuBarView.swift` — Menu-bar popover UI (status, Dry Run preview, Run Now, Undo log, FDA/error banner).
- `Sources/DeskJanitorApp/RulesSettingsView.swift` — Rules & Settings window (watched folders, live-parsed rule editor, sweep cadence, FDA status, Reveal Config).
- `Sources/DeskJanitorApp/DeskJanitorApp.swift` — `@main` SwiftUI app entry point.
- `scripts/build-app.sh` — Builds release binary and assembles `build/DeskJanitor.app`.

---

### Task 1: Project Scaffold, Core Models & Persistence Store

**Files:**
- Create: `Package.swift`
- Create: `Sources/DeskJanitorCore/Models.swift`
- Create: `Sources/DeskJanitorCore/PersistenceStore.swift`
- Test: `Tests/DeskJanitorCoreTests/PersistenceStoreTests.swift`

**Interfaces:**
- Consumes: Foundation only.
- Produces:
  - `FileKind: String, Codable, Equatable, Sendable` (`.screenshots`, `.pdfs`, `.installers`, `.images`, `.archives`, `.videos`, `.anyFile`, `.extensions([String])` — modeled as enum with `Codable`)
  - `RuleCondition: Codable, Equatable, Sendable` (`.folderScope(String)`, `.olderThan(TimeInterval)`, `.filenameGlob(String)`, `.filenameContains(String)`)
  - `RuleAction: Codable, Equatable, Sendable` (`.move(destination: String)`, `.trash`, `.rename(pattern: String)`, `.moveAndRename(destination: String, pattern: String)`)
  - `RuleSpec: Equatable, Sendable` (`target: FileKind`, `conditions: [RuleCondition]`, `action: RuleAction`, `var summary: String`)
  - `UserRule: Identifiable, Codable, Equatable, Sendable` (`id: UUID`, `text: String`, `isEnabled: Bool`)
  - `AppConfig: Codable, Equatable, Sendable` (`watchedFolders: [String]`, `rules: [UserRule]`, `isPaused: Bool`, `sweepIntervalMinutes: Int`, `static func defaultConfig(homeDirectory: String) -> AppConfig`)
  - `ActionType: String, Codable, Equatable, Sendable` (`.move`, `.rename`, `.moveAndRename`, `.trash`)
  - `ActionStatus: String, Codable, Equatable, Sendable` (`.applied`, `.undone`)
  - `PlannedAction: Identifiable, Equatable, Sendable` (`id: UUID`, `ruleId: UUID`, `ruleSummary: String`, `actionType: ActionType`, `sourcePath: String`, `destinationPath: String?`)
  - `ActionRecord: Identifiable, Codable, Equatable, Sendable` (`id: UUID`, `batchId: UUID`, `timestamp: Date`, `ruleId: UUID`, `ruleSummary: String`, `actionType: ActionType`, `sourcePath: String`, `destinationPath: String`, `status: ActionStatus`)
  - `ExecutionResult: Equatable, Sendable` (`batchId: UUID`, `applied: [ActionRecord]`, `errors: [ActionFailure]`)
  - `ActionFailure: Identifiable, Equatable, Sendable` (`id: UUID`, `sourcePath: String`, `message: String`)
  - `UndoError: Error, Equatable, Sendable` (`.recordNotFound`, `.alreadyUndone`, `.destinationMissing(String)`, `.sourceOccupied(String)`, `.fullDiskAccessRequired(trashPath: String)`, `.ioFailure(String)`)
  - `PersistenceStore` (`init(baseDirectory: URL)`, `loadConfig(homeDirectory: String) throws -> AppConfig`, `saveConfig(_ config: AppConfig) throws`, `loadHistory() throws -> [ActionRecord]`, `saveHistory(_ records: [ActionRecord]) throws`, `var configURL: URL`, `var historyURL: URL`)

- [ ] **Step 1: Initialize git repo and create `Package.swift`**

Initialize git in `/Users/ganesh/.gemini/antigravity/scratch/desk-janitor` (with a `.gitignore` for `.build/`, `build/`, `.DS_Store`) and write `Package.swift` with `swift-tools-version: 6.0`, `platforms: [.macOS(.v14)]`, targets `DeskJanitorCore` (library), `DeskJanitorApp` (executable depending on `DeskJanitorCore`), and `DeskJanitorCoreTests` (testTarget depending on `DeskJanitorCore`). Add a minimal placeholder `Sources/DeskJanitorApp/DeskJanitorApp.swift` (`@main struct Placeholder { static func main() {} }`) so `swift test` compiles cleanly.

- [ ] **Step 2: Write the failing test in `Tests/DeskJanitorCoreTests/PersistenceStoreTests.swift`**

```swift
import XCTest
@testable import DeskJanitorCore

final class PersistenceStoreTests: XCTestCase {
    func testDefaultConfigWhenMissingStartsPausedWithThreeStarterRules() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PersistenceStore(baseDirectory: dir)

        let config = try store.loadConfig(homeDirectory: "/Users/tester")
        XCTAssertTrue(config.isPaused)
        XCTAssertEqual(config.sweepIntervalMinutes, 15)
        XCTAssertEqual(config.watchedFolders, ["/Users/tester/Desktop", "/Users/tester/Downloads"])
        XCTAssertEqual(config.rules.count, 3)
        XCTAssertEqual(config.rules[0].text, "Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}")
        XCTAssertEqual(config.rules[1].text, "Move PDFs older than 3 days to ~/Documents/PDFs/{YYYY-MM}")
        XCTAssertEqual(config.rules[2].text, "Move installers older than 7 days to Trash")
    }

    func testSaveAndLoadConfigRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PersistenceStore(baseDirectory: dir)

        var config = AppConfig.defaultConfig(homeDirectory: "/Users/tester")
        config.isPaused = false
        config.sweepIntervalMinutes = 5
        try store.saveConfig(config)

        let reloaded = try store.loadConfig(homeDirectory: "/Users/tester")
        XCTAssertEqual(reloaded, config)
    }

    func testSaveHistoryCapsAt500MostRecentRecords() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PersistenceStore(baseDirectory: dir)

        let records = (0..<550).map { idx in
            ActionRecord(
                id: UUID(),
                batchId: UUID(),
                timestamp: Date(timeIntervalSince1970: Double(idx)),
                ruleId: UUID(),
                ruleSummary: "rule-\(idx)",
                actionType: .move,
                sourcePath: "/tmp/src-\(idx)",
                destinationPath: "/tmp/dst-\(idx)",
                status: .applied
            )
        }
        try store.saveHistory(records)

        let reloaded = try store.loadHistory()
        XCTAssertEqual(reloaded.count, 500)
        XCTAssertEqual(reloaded.first?.ruleSummary, "rule-549")
        XCTAssertEqual(reloaded.last?.ruleSummary, "rule-50")
    }
}
```

- [ ] **Step 3: Run test to verify it fails**

Run: `swift test --filter PersistenceStoreTests`
Expected: FAIL (compile error: `PersistenceStore`, `AppConfig`, `ActionRecord` not defined).

- [ ] **Step 4: Implement `Sources/DeskJanitorCore/Models.swift` and `Sources/DeskJanitorCore/PersistenceStore.swift`**

Implement all types listed in `Interfaces` in `Models.swift`. In `PersistenceStore.swift`, create `baseDirectory` on save if missing, encode with `.prettyPrinted` + `.sortedKeys` + `.iso8601` date strategy, write atomically (`options: .atomic`), and in `saveHistory` sort descending by `timestamp` and keep `prefix(500)`.

- [ ] **Step 5: Run tests to verify they pass**

Run: `swift test --filter PersistenceStoreTests`
Expected: PASS (3 tests passing).

- [ ] **Step 6: Commit**

```bash
git add .gitignore Package.swift Sources/DeskJanitorCore/Models.swift Sources/DeskJanitorCore/PersistenceStore.swift Sources/DeskJanitorApp/DeskJanitorApp.swift Tests/DeskJanitorCoreTests/PersistenceStoreTests.swift docs/
git commit -m "feat: scaffold SwiftPM package, core models, and atomic JSON persistence"
```

---

### Task 2: Plain-English Rule Parser & Live Summary

**Files:**
- Create: `Sources/DeskJanitorCore/RuleParser.swift`
- Test: `Tests/DeskJanitorCoreTests/RuleParserTests.swift`

**Interfaces:**
- Consumes: `FileKind`, `RuleCondition`, `RuleAction`, `RuleSpec` from Task 1.
- Produces:
  - `RuleParseError: Error, Equatable, LocalizedError, Sendable`
  - `RuleParser.parse(_ rawText: String) -> Result<RuleSpec, RuleParseError>`
  - `RuleSpec.summary: String` (concise human-readable summary for the live preview pill, e.g. `Screenshots • older than 1 day → ~/Pictures/Screenshots/{YYYY-MM}`)

- [ ] **Step 1: Write the failing tests in `Tests/DeskJanitorCoreTests/RuleParserTests.swift`**

```swift
import XCTest
@testable import DeskJanitorCore

final class RuleParserTests: XCTestCase {
    func testParsesStarterRules() throws {
        let r1 = try RuleParser.parse("Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}").get()
        XCTAssertEqual(r1.target, .screenshots)
        XCTAssertEqual(r1.conditions, [.olderThan(86_400)])
        XCTAssertEqual(r1.action, .move(destination: "~/Pictures/Screenshots/{YYYY-MM}"))

        let r2 = try RuleParser.parse("Move PDFs older than 3 days to ~/Documents/PDFs/{YYYY-MM}").get()
        XCTAssertEqual(r2.target, .pdfs)
        XCTAssertEqual(r2.conditions, [.olderThan(3 * 86_400)])
        XCTAssertEqual(r2.action, .move(destination: "~/Documents/PDFs/{YYYY-MM}"))

        let r3 = try RuleParser.parse("Move installers older than 7 days to Trash").get()
        XCTAssertEqual(r3.target, .installers)
        XCTAssertEqual(r3.conditions, [.olderThan(7 * 86_400)])
        XCTAssertEqual(r3.action, .trash)
    }

    func testParsesTrashArchiveRenameAndCombinedActions() throws {
        let trash = try RuleParser.parse("Trash .log files in Downloads older than 12 hours").get()
        XCTAssertEqual(trash.target, .extensions(["log"]))
        XCTAssertEqual(trash.conditions, [.folderScope("Downloads"), .olderThan(12 * 3_600)])
        XCTAssertEqual(trash.action, .trash)

        let archive = try RuleParser.parse("Archive archives older than 2 weeks to ~/Downloads/Archive/{YYYY}").get()
        XCTAssertEqual(archive.target, .archives)
        XCTAssertEqual(archive.conditions, [.olderThan(14 * 86_400)])
        XCTAssertEqual(archive.action, .move(destination: "~/Downloads/Archive/{YYYY}"))

        let rename = try RuleParser.parse(#"Rename screenshots in Desktop containing "zoom" to {YYYY-MM-DD}_{name}.{ext}"#).get()
        XCTAssertEqual(rename.target, .screenshots)
        XCTAssertEqual(rename.conditions, [.folderScope("Desktop"), .filenameContains("zoom")])
        XCTAssertEqual(rename.action, .rename(pattern: "{YYYY-MM-DD}_{name}.{ext}"))

        let combined = try RuleParser.parse(#"Move PDFs named "*invoice*" to ~/Documents/Finance/{YYYY} and rename to {YYYY-MM-DD}_{name}.{ext}"#).get()
        XCTAssertEqual(combined.target, .pdfs)
        XCTAssertEqual(combined.conditions, [.filenameGlob("*invoice*")])
        XCTAssertEqual(combined.action, .moveAndRename(destination: "~/Documents/Finance/{YYYY}", pattern: "{YYYY-MM-DD}_{name}.{ext}"))
    }

    func testRejectsEmptyOrAmbiguousRulesWithClearError() {
        for bad in ["", "   ", "Organize my desktop nicely", "Move screenshots to", "Rename PDFs"] {
            let result = RuleParser.parse(bad)
            if case .success(let spec) = result {
                XCTFail("Expected parse error for '\(bad)', got \(spec)")
            }
        }
    }

    func testSummaryIsHumanReadable() throws {
        let spec = try RuleParser.parse("Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}").get()
        XCTAssertEqual(spec.summary, "Screenshots • older than 1 day → ~/Pictures/Screenshots/{YYYY-MM}")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter RuleParserTests`
Expected: FAIL (`RuleParser` not defined).

- [ ] **Step 3: Implement `Sources/DeskJanitorCore/RuleParser.swift`**

Implement deterministic case-insensitive parsing:
- Leading verb: `move`, `archive` (alias for move), `trash`, `rename`.
- Split action suffix (`and rename to <pattern>`, `to Trash`, `to <dest>` for move/archive, `to <pattern>` for rename); error if required destination/pattern is missing or empty.
- Parse target prefix: `screenshots`/`screenshot`, `pdfs`/`pdf`, `installers`/`installer`, `images`/`image`, `archives`/`archive`, `videos`/`video`, `files`/`file`, or one/more `.ext` tokens (optionally followed by `files`).
- Parse combinable filters in any order: `in Desktop` / `in Downloads` / `in "<name>"`, `older than <N> <minute(s)|hour(s)|day(s)|week(s)>`, `named "<glob>"`, `containing "<text>"`. Reject unrecognized leftover tokens so ambiguous English never guesses silently.
- Implement `RuleSpec.summary` formatting target, bullet-separated conditions, and `→` destination/action.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter RuleParserTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/DeskJanitorCore/RuleParser.swift Tests/DeskJanitorCoreTests/RuleParserTests.swift
git commit -m "feat: add deterministic plain-English rule parser and live summary"
```

---

### Task 3: Extended Attributes, File Matcher & Conflict Resolver

**Files:**
- Create: `Sources/DeskJanitorCore/ExtendedAttributes.swift`
- Create: `Sources/DeskJanitorCore/ConflictResolver.swift`
- Create: `Sources/DeskJanitorCore/FileMatcher.swift`
- Test: `Tests/DeskJanitorCoreTests/FileMatcherTests.swift`

**Interfaces:**
- Consumes: `FileKind`, `RuleCondition`, `RuleSpec` from Task 1.
- Produces:
  - `ExtendedAttributes` (`static let screenCaptureKey = "com.apple.metadata:kMDItemIsScreenCapture"`, `static let appliedRulesKey = "com.deskjanitor.applied-rules"`, `static func hasAttribute(_ name: String, at url: URL) -> Bool`, `static func appliedRuleIDs(at url: URL) -> Set<UUID>`, `static func addAppliedRuleID(_ id: UUID, at url: URL) throws`, `static func removeAppliedRuleID(_ id: UUID, at url: URL) throws`)
  - `ConflictResolver.resolveUniqueDestination(for targetURL: URL, exists: (URL) -> Bool) -> URL`
  - `FileMetadata: Sendable` (`url: URL`, `watchedFolderURL: URL`, `isDirectory: Bool`, `isHidden: Bool`, `creationDate: Date`, `modificationDate: Date`, `isScreenCaptureXattr: Bool`, `appliedRuleIDs: Set<UUID>`)
  - `FileMatcher` (`static let settleInterval: TimeInterval = 10`, `static let ignoredExtensions: Set<String> = ["download", "crdownload", "part", "tmp"]`, `static func isEligible(_ file: FileMetadata, now: Date) -> Bool`, `static func matches(file: FileMetadata, ruleId: UUID, spec: RuleSpec, now: Date) -> Bool`, `static func expandTokens(_ template: String, for file: FileMetadata, homeDirectory: String, timeZone: TimeZone = .current) -> String`, `static func matchesGlob(_ text: String, pattern: String) -> Bool`)

- [ ] **Step 1: Write the failing tests in `Tests/DeskJanitorCoreTests/FileMatcherTests.swift`**

```swift
import XCTest
@testable import DeskJanitorCore

final class FileMatcherTests: XCTestCase {
    func testEligibilitySkipsHiddenDirsPartialDownloadsAndFreshFiles() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let old = now.addingTimeInterval(-60)
        let fresh = now.addingTimeInterval(-3)
        let desktop = URL(fileURLWithPath: "/Users/me/Desktop")

        XCTAssertFalse(FileMatcher.isEligible(.init(url: desktop.appendingPathComponent(".DS_Store"), watchedFolderURL: desktop, isDirectory: false, isHidden: true, creationDate: old, modificationDate: old, isScreenCaptureXattr: false, appliedRuleIDs: []), now: now))
        XCTAssertFalse(FileMatcher.isEligible(.init(url: desktop.appendingPathComponent("Folder"), watchedFolderURL: desktop, isDirectory: true, isHidden: false, creationDate: old, modificationDate: old, isScreenCaptureXattr: false, appliedRuleIDs: []), now: now))
        for ext in ["download", "crdownload", "part", "tmp"] {
            XCTAssertFalse(FileMatcher.isEligible(.init(url: desktop.appendingPathComponent("file.\(ext)"), watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: old, modificationDate: old, isScreenCaptureXattr: false, appliedRuleIDs: []), now: now))
        }
        XCTAssertFalse(FileMatcher.isEligible(.init(url: desktop.appendingPathComponent("Screenshot 2026-12-24 at 9.42.28 PM.png"), watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: fresh, modificationDate: fresh, isScreenCaptureXattr: true, appliedRuleIDs: []), now: now))
        XCTAssertTrue(FileMatcher.isEligible(.init(url: desktop.appendingPathComponent("Screenshot 2026-12-24 at 9.42.28 PM.png"), watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: old, modificationDate: old, isScreenCaptureXattr: true, appliedRuleIDs: []), now: now))
    }

    func testScreenshotMatchingUsesXattrOrDefaultFilenameAndSkipsAlreadyAppliedRule() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let twoDaysAgo = now.addingTimeInterval(-2 * 86_400)
        let desktop = URL(fileURLWithPath: "/Users/me/Desktop")
        let ruleId = UUID()
        let spec = try RuleParser.parse("Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}").get()

        let byName = FileMetadata(url: desktop.appendingPathComponent("Screenshot 2026-12-24 at 9.42.28 PM.png"), watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: twoDaysAgo, modificationDate: twoDaysAgo, isScreenCaptureXattr: false, appliedRuleIDs: [])
        XCTAssertTrue(FileMatcher.matches(file: byName, ruleId: ruleId, spec: spec, now: now))

        let byXattr = FileMetadata(url: desktop.appendingPathComponent("custom-capture.png"), watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: twoDaysAgo, modificationDate: twoDaysAgo, isScreenCaptureXattr: true, appliedRuleIDs: [])
        XCTAssertTrue(FileMatcher.matches(file: byXattr, ruleId: ruleId, spec: spec, now: now))

        let alreadyApplied = FileMetadata(url: byName.url, watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: twoDaysAgo, modificationDate: twoDaysAgo, isScreenCaptureXattr: false, appliedRuleIDs: [ruleId])
        XCTAssertFalse(FileMatcher.matches(file: alreadyApplied, ruleId: ruleId, spec: spec, now: now))
    }

    func testTokenExpansionAndConflictResolver() {
        var comps = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(secondsFromGMT: 0), year: 2026, month: 12, day: 24)
        let date = comps.date!
        let file = FileMetadata(url: URL(fileURLWithPath: "/Users/me/Downloads/receipt.pdf"), watchedFolderURL: URL(fileURLWithPath: "/Users/me/Downloads"), isDirectory: false, isHidden: false, creationDate: date, modificationDate: date, isScreenCaptureXattr: false, appliedRuleIDs: [])

        let expanded = FileMatcher.expandTokens("~/Documents/{YYYY-MM}/{YYYY-MM-DD}_{name}.{ext}", for: file, homeDirectory: "/Users/me", timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(expanded, "/Users/me/Documents/2026-12/2026-12-24_receipt.pdf")

        let existing: Set<String> = ["/tmp/a.png", "/tmp/a-2.png"]
        let resolved = ConflictResolver.resolveUniqueDestination(for: URL(fileURLWithPath: "/tmp/a.png")) { existing.contains($0.path) }
        XCTAssertEqual(resolved.path, "/tmp/a-3.png")
    }

    func testExtendedAttributesAddReadAndRemoveRuleID() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("xattr-test-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let id1 = UUID()
        let id2 = UUID()
        XCTAssertTrue(ExtendedAttributes.appliedRuleIDs(at: url).isEmpty)

        try ExtendedAttributes.addAppliedRuleID(id1, at: url)
        try ExtendedAttributes.addAppliedRuleID(id2, at: url)
        XCTAssertEqual(ExtendedAttributes.appliedRuleIDs(at: url), [id1, id2])

        try ExtendedAttributes.removeAppliedRuleID(id1, at: url)
        XCTAssertEqual(ExtendedAttributes.appliedRuleIDs(at: url), [id2])

        try ExtendedAttributes.removeAppliedRuleID(id2, at: url)
        XCTAssertTrue(ExtendedAttributes.appliedRuleIDs(at: url).isEmpty)
        XCTAssertFalse(ExtendedAttributes.hasAttribute(ExtendedAttributes.appliedRulesKey, at: url))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter FileMatcherTests`
Expected: FAIL (`FileMatcher`, `ConflictResolver`, `ExtendedAttributes` not defined).

- [ ] **Step 3: Implement `ExtendedAttributes.swift`, `ConflictResolver.swift`, and `FileMatcher.swift`**

- `ExtendedAttributes.swift`: Use Darwin `getxattr`, `setxattr`, `removexattr` on `url.path`; store comma-separated UUID strings under `com.deskjanitor.applied-rules`, removing the xattr completely when the set becomes empty.
- `ConflictResolver.swift`: Loop suffix `-2`, `-3`, ... inserting before `pathExtension` (or appending if no extension).
- `FileMatcher.swift`: Implement `isEligible`, `matches` (checking `appliedRuleIDs.contains(ruleId)` first, then `FileKind` including `Screenshot`/`Screen Shot` prefix regex + image ext or `isScreenCaptureXattr`, then each `RuleCondition` using `modificationDate` for `.olderThan`), `expandTokens` (expanding leading `~/`, `{YYYY}`, `{MM}`, `{DD}`, `{YYYY-MM}`, `{YYYY-MM-DD}`, `{name}`, `{ext}` using `creationDate` with optional `timeZone: TimeZone = .current`), and case-insensitive `*` glob matching.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter FileMatcherTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/DeskJanitorCore/ExtendedAttributes.swift Sources/DeskJanitorCore/ConflictResolver.swift Sources/DeskJanitorCore/FileMatcher.swift Tests/DeskJanitorCoreTests/FileMatcherTests.swift
git commit -m "feat: add xattr loop tracking, file matcher, token expansion, and conflict resolver"
```

---

### Task 4: Janitor Engine (Dry Run, Execution, Trash & Undo)

**Files:**
- Create: `Sources/DeskJanitorCore/JanitorEngine.swift`
- Test: `Tests/DeskJanitorCoreTests/JanitorEngineTests.swift`

**Interfaces:**
- Consumes: `Models`, `PersistenceStore` (Task 1), `RuleParser` (Task 2), `ExtendedAttributes`, `FileMatcher`, `ConflictResolver` (Task 3).
- Produces:
  - `FileOperations: Sendable` protocol (`listFiles(in folderURL: URL) throws -> [FileMetadata]`, `fileExists(at url: URL) -> Bool`, `createDirectoryIfNeeded(at url: URL) throws`, `moveItem(at src: URL, to dst: URL) throws`, `trashItem(at src: URL) throws -> URL`, `addAppliedRuleID(_ id: UUID, at url: URL) throws`, `removeAppliedRuleID(_ id: UUID, at url: URL) throws`) + `LiveFileOperations: FileOperations`
  - `JanitorEngine` (`init(store: PersistenceStore, fileOps: FileOperations = LiveFileOperations(), homeDirectory: String = NSHomeDirectory())`, `func dryRun(config: AppConfig, now: Date = Date()) -> [PlannedAction]`, `func execute(planned: [PlannedAction], now: Date = Date()) -> ExecutionResult`, `func runSweep(config: AppConfig, now: Date = Date()) -> ExecutionResult`, `func undo(recordId: UUID) -> Result<ActionRecord, UndoError>`, `func undoBatch(batchId: UUID) -> (undone: [ActionRecord], failures: [(ActionRecord, UndoError)])`)

- [ ] **Step 1: Write the failing tests in `Tests/DeskJanitorCoreTests/JanitorEngineTests.swift`**

Write tests covering:
1. `testDryRunDoesNotMoveFilesAndSkipsUnparseableRules` — puts a valid screenshot + an invalid rule above a valid rule; verifies `dryRun` returns the planned move without touching disk.
2. `testExecuteMoveWithConflictAppendsSuffixAndUndoRestoresOriginal` — pre-creates conflicting destination file; runs `runSweep`, verifies `-2` suffix is created and recorded in `history.json`, then calls `undo(recordId:)` and verifies original file is restored and record is marked `.undone`.
3. `testInPlaceRenameDoesNotLoopOnSecondSweepAndReenablesAfterUndo` — uses `Rename screenshots to work-{name}.{ext}` on a real temp file; first `runSweep` renames once, second `runSweep` is a no-op (0 actions), `undo` restores original name and clears xattr, third `runSweep` matches again.
4. `testUndoRefusesToOverwriteOccupiedSource` — moves file, creates a new file at `sourcePath`, calls `undo(recordId:)`, asserts `.failure(.sourceOccupied(...))` and neither file is overwritten.
5. `testTrashUndoHandlesEPERMAsFullDiskAccessRequiredAndMissingAsDestinationMissing` — uses a mock `FileOperations` returning `NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))` on `moveItem` from Trash and verifies `.failure(.fullDiskAccessRequired(trashPath:))` leaves record `.applied`; also tests missing trashed file returning `.failure(.destinationMissing(...))`.
6. `testUndoBatchReversesAllAppliedRecordsInBatch` — moves 2 files in one sweep, calls `undoBatch(batchId:)`, verifies both are restored.

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter JanitorEngineTests`
Expected: FAIL (`JanitorEngine`, `FileOperations` not defined).

- [ ] **Step 3: Implement `Sources/DeskJanitorCore/JanitorEngine.swift`**

Key behaviors:
- `dryRun`: Pre-parse enabled rules (skipping any that fail `RuleParser.parse`). For each watched folder, list files, filter by `FileMatcher.isEligible`, evaluate rules top-to-bottom (first match wins). Compute target destination; treat `source == destination` as a no-op before conflict resolution; also treat a `Move` whose resolved destination directory equals the source file's own watched folder with the same filename as a no-op.
- `execute`: Generate one `batchId` for the run. For each `PlannedAction`, re-resolve destination with `ConflictResolver.resolveUniqueDestination` right before moving (handling same-batch collisions too), create parent directory if needed, perform `moveItem` or `trashItem`, stamp `ruleId` via `addAppliedRuleID` on the resulting URL (best-effort on Trash if xattr write isn't permitted), and append `ActionRecord`. Persist `history.json` atomically after the batch.
- `undo`: Look up record in `history.json`. Check `.applied`, verify `destinationPath` exists (else `.destinationMissing`), verify `sourcePath` does not exist (else `.sourceOccupied`), create parent dir of `sourcePath` if needed, call `moveItem(at: destURL, to: srcURL)`. Map `EPERM`/`EACCES` when `actionType == .trash` to `.fullDiskAccessRequired(trashPath: record.destinationPath)`. On success, call `removeAppliedRuleID`, mark record `.undone`, and atomically persist `history.json`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter JanitorEngineTests`
Expected: PASS (all 6 tests passing).

- [ ] **Step 5: Commit**

```bash
git add Sources/DeskJanitorCore/JanitorEngine.swift Tests/DeskJanitorCoreTests/JanitorEngineTests.swift
git commit -m "feat: add JanitorEngine with dry-run, conflict-safe execution, Trash undo, and loop prevention"
```

---

### Task 5: Folder Watcher (Debounced Events & Periodic Sweep)

**Files:**
- Create: `Sources/DeskJanitorCore/FolderWatcher.swift`
- Test: `Tests/DeskJanitorCoreTests/FolderWatcherTests.swift`

**Interfaces:**
- Consumes: Foundation, Dispatch.
- Produces:
  - `FolderWatcher` (`init(debounceSeconds: TimeInterval = 2.0, onTrigger: @escaping @Sendable () -> Void)`, `func start(folders: [URL], sweepIntervalMinutes: Int)`, `func stop()`)

- [ ] **Step 1: Write the failing test in `Tests/DeskJanitorCoreTests/FolderWatcherTests.swift`**

```swift
import XCTest
@testable import DeskJanitorCore

final class FolderWatcherTests: XCTestCase {
    func testDebouncesMultipleFileEventsIntoSingleTrigger() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let exp = expectation(description: "debounced trigger")
        exp.expectedFulfillmentCount = 1
        exp.assertForOverFulfill = true

        let watcher = FolderWatcher(debounceSeconds: 0.25) {
            exp.fulfill()
        }
        watcher.start(folders: [dir], sweepIntervalMinutes: 60)
        defer { watcher.stop() }

        try Data("1".utf8).write(to: dir.appendingPathComponent("a.txt"))
        try Data("2".utf8).write(to: dir.appendingPathComponent("b.txt"))

        wait(for: [exp], timeout: 2.0)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter FolderWatcherTests`
Expected: FAIL (`FolderWatcher` not defined).

- [ ] **Step 3: Implement `Sources/DeskJanitorCore/FolderWatcher.swift`**

Open each folder with `open(path, O_EVTONLY)` and attach a `DispatchSource.makeFileSystemObjectSource(fileDescriptor:eventMask: .write, queue: queue)` whose cancel handler closes the FD. On event, cancel/reschedule a `DispatchWorkItem` after `debounceSeconds` that calls `onTrigger()`. Also schedule a `DispatchSourceTimer` firing every `max(1, sweepIntervalMinutes) * 60` seconds calling `onTrigger()`. `stop()` cancels all sources, pending debounce work item, and timer cleanly.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter FolderWatcherTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/DeskJanitorCore/FolderWatcher.swift Tests/DeskJanitorCoreTests/FolderWatcherTests.swift
git commit -m "feat: add debounced DispatchSource folder watcher and periodic sweep timer"
```

---

### Task 6: SwiftUI Menu-Bar App, Settings Window & `.app` Bundle Script

**Files:**
- Create: `Sources/DeskJanitorApp/PermissionsHelper.swift`
- Create: `Sources/DeskJanitorApp/JanitorViewModel.swift`
- Create: `Sources/DeskJanitorApp/MenuBarView.swift`
- Create: `Sources/DeskJanitorApp/RulesSettingsView.swift`
- Modify: `Sources/DeskJanitorApp/DeskJanitorApp.swift`
- Create: `scripts/build-app.sh`

**Interfaces:**
- Consumes: All public types from `DeskJanitorCore` (`PersistenceStore`, `RuleParser`, `JanitorEngine`, `FolderWatcher`, `AppConfig`, `UserRule`, `PlannedAction`, `ActionRecord`, `UndoError`).
- Produces: Executable `DeskJanitorApp` and build script `scripts/build-app.sh` producing `build/DeskJanitor.app`.

- [ ] **Step 1: Implement `PermissionsHelper.swift` and `JanitorViewModel.swift`**

- `PermissionsHelper`:
  - `static func hasFullDiskAccess() -> Bool` — attempts `FileManager.default.contentsOfDirectory(atPath: NSHomeDirectory() + "/.Trash")`; returns `true` on success, `false` on error.
  - `static func openFullDiskAccessSettings()` — opens `URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!` via `NSWorkspace.shared.open`.
  - `static func revealInFinder(path: String)` — `NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])`.
- `JanitorViewModel` (`@MainActor @Observable`):
  - Holds `config: AppConfig`, `history: [ActionRecord]`, `dryRunPreview: [PlannedAction]?`, `errorBanner: String?`, `fdaBlockedTrashPath: String?`, `hasFullDiskAccess: Bool`.
  - Initializes `PersistenceStore` at `~/Library/Application Support/DeskJanitor`, loads `config` and `history`, and starts/stops `FolderWatcher` based on `config.isPaused`.
  - Exposes `togglePaused()`, `runDryRun()`, `executeDryRun()`, `dismissDryRun()`, `runNow()`, `undo(record:)`, `undoLastRun()`, `saveConfig()`, `addFolder()`, `removeFolder(at:)`, `addRule()`, `deleteRule(id:)`, `moveRule(id:direction:)`, `refreshFDAStatus()`, `revealConfigInFinder()`.

- [ ] **Step 2: Implement `MenuBarView.swift`, `RulesSettingsView.swift`, and `DeskJanitorApp.swift`**

- `MenuBarView`: Compact 380px-wide SwiftUI popover with:
  - Header showing status dot (`Watching` / `Paused`), Pause/Resume toggle, `Dry Run`, `Run Now`, `Rules & Settings…` (using `@Environment(\.openWindow)` + `NSApp.activate(ignoringOtherApps: true)`), and `Quit`.
  - Inline error banner when `errorBanner != nil`; when `fdaBlockedTrashPath != nil`, shows **"Open Full Disk Access"** and **"Reveal in Trash"** buttons.
  - Dry Run preview section when `dryRunPreview != nil` listing `source → destination` (or "No files match your enabled rules right now.") with **"Run These N Actions"** and **"Dismiss"**.
  - Recent Activity & Undo Log (`ScrollView` of `history`), with **"Undo Last Run"** button when the latest batch has >1 applied records, per-item **Undo** button for `.applied` items, and dimmed "Undone" badge for `.undone` items.
- `RulesSettingsView`: Standard macOS settings window (~640×540) with:
  - **Watched Folders** list + Add (`NSOpenPanel` choosing directories) / Remove buttons.
  - **Plain-English Rules** list: toggle, text field editing `rule.text`, up/down reorder, delete, and live parsed preview below each row via `RuleParser.parse(rule.text)` (green/secondary summary or red inline parse error).
  - **Cadence & Permissions**: sweep interval picker (`5`, `15`, `30`, `60` minutes), Full Disk Access status indicator + **"Open System Settings"** + **"Refresh"** button, and **"Reveal Config in Finder"** button.
- `DeskJanitorApp`: `@main struct DeskJanitorApp: App` with `MenuBarExtra("DeskJanitor", systemImage: "sparkles.rectangle.stack")` using `.menuBarExtraStyle(.window)` and `Window("DeskJanitor — Rules & Settings", id: "settings")`.

- [ ] **Step 3: Create `scripts/build-app.sh`**

Shell script (`chmod +x`) that runs `swift build -c release`, creates `build/DeskJanitor.app/Contents/MacOS/` and `Contents/Info.plist` (`CFBundleExecutable = DeskJanitorApp`, `CFBundleIdentifier = com.deskjanitor.app`, `CFBundleName = DeskJanitor`, `LSUIElement = true`, `LSMinimumSystemVersion = 14.0`, `NSDesktopFolderUsageDescription`, `NSDownloadsFolderUsageDescription`), copies `.build/release/DeskJanitorApp` into `Contents/MacOS/`, and prints the resulting `.app` path.

- [ ] **Step 4: Verify full test suite and `.app` build**

Run: `swift test && ./scripts/build-app.sh`
Expected: All `DeskJanitorCoreTests` pass, release build succeeds, and `build/DeskJanitor.app/Contents/MacOS/DeskJanitorApp` exists.

- [ ] **Step 5: Commit**

```bash
git add Sources/DeskJanitorApp/ scripts/build-app.sh
git commit -m "feat: add SwiftUI menu-bar UI, rules/settings window, and .app bundle script"
```
