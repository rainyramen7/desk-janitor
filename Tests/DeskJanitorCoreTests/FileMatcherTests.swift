import Foundation
import Testing
@testable import DeskJanitorCore

@Suite("FileMatcherTests")
struct FileMatcherTests {
    @Test func eligibilitySkipsHiddenDirsPartialDownloadsAndFreshFiles() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let old = now.addingTimeInterval(-60)
        let fresh = now.addingTimeInterval(-3)
        let desktop = URL(fileURLWithPath: "/Users/me/Desktop")

        #expect(!FileMatcher.isEligible(.init(url: desktop.appendingPathComponent(".DS_Store"), watchedFolderURL: desktop, isDirectory: false, isHidden: true, creationDate: old, modificationDate: old, isScreenCaptureXattr: false, appliedRuleIDs: []), now: now))
        #expect(!FileMatcher.isEligible(.init(url: desktop.appendingPathComponent("Folder"), watchedFolderURL: desktop, isDirectory: true, isHidden: false, creationDate: old, modificationDate: old, isScreenCaptureXattr: false, appliedRuleIDs: []), now: now))
        for ext in ["download", "crdownload", "part", "tmp"] {
            #expect(!FileMatcher.isEligible(.init(url: desktop.appendingPathComponent("file.\(ext)"), watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: old, modificationDate: old, isScreenCaptureXattr: false, appliedRuleIDs: []), now: now))
        }
        #expect(!FileMatcher.isEligible(.init(url: desktop.appendingPathComponent("Screenshot 2026-12-24 at 9.42.28 PM.png"), watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: fresh, modificationDate: fresh, isScreenCaptureXattr: true, appliedRuleIDs: []), now: now))
        #expect(FileMatcher.isEligible(.init(url: desktop.appendingPathComponent("Screenshot 2026-12-24 at 9.42.28 PM.png"), watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: old, modificationDate: old, isScreenCaptureXattr: true, appliedRuleIDs: []), now: now))
    }

    @Test func screenshotMatchingUsesXattrOrDefaultFilenameAndSkipsAlreadyAppliedRule() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let twoDaysAgo = now.addingTimeInterval(-2 * 86_400)
        let desktop = URL(fileURLWithPath: "/Users/me/Desktop")
        let ruleId = UUID()
        let spec = try RuleParser.parse("Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}").get()

        let byName = FileMetadata(url: desktop.appendingPathComponent("Screenshot 2026-12-24 at 9.42.28 PM.png"), watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: twoDaysAgo, modificationDate: twoDaysAgo, isScreenCaptureXattr: false, appliedRuleIDs: [])
        #expect(FileMatcher.matches(file: byName, ruleId: ruleId, spec: spec, now: now))

        let byXattr = FileMetadata(url: desktop.appendingPathComponent("custom-capture.png"), watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: twoDaysAgo, modificationDate: twoDaysAgo, isScreenCaptureXattr: true, appliedRuleIDs: [])
        #expect(FileMatcher.matches(file: byXattr, ruleId: ruleId, spec: spec, now: now))

        let alreadyApplied = FileMetadata(url: byName.url, watchedFolderURL: desktop, isDirectory: false, isHidden: false, creationDate: twoDaysAgo, modificationDate: twoDaysAgo, isScreenCaptureXattr: false, appliedRuleIDs: [ruleId])
        #expect(!FileMatcher.matches(file: alreadyApplied, ruleId: ruleId, spec: spec, now: now))
    }

    @Test func tokenExpansionAndConflictResolver() {
        let comps = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(secondsFromGMT: 0), year: 2026, month: 12, day: 24)
        let date = comps.date!
        let file = FileMetadata(url: URL(fileURLWithPath: "/Users/me/Downloads/receipt.pdf"), watchedFolderURL: URL(fileURLWithPath: "/Users/me/Downloads"), isDirectory: false, isHidden: false, creationDate: date, modificationDate: date, isScreenCaptureXattr: false, appliedRuleIDs: [])

        let expanded = FileMatcher.expandTokens("~/Documents/{YYYY-MM}/{YYYY-MM-DD}_{name}.{ext}", for: file, homeDirectory: "/Users/me", timeZone: TimeZone(secondsFromGMT: 0)!)
        #expect(expanded == "/Users/me/Documents/2026-12/2026-12-24_receipt.pdf")

        let existing: Set<String> = ["/tmp/a.png", "/tmp/a-2.png"]
        let resolved = ConflictResolver.resolveUniqueDestination(for: URL(fileURLWithPath: "/tmp/a.png")) { existing.contains($0.path) }
        #expect(resolved.path == "/tmp/a-3.png")
    }

    @Test func extendedAttributesAddReadAndRemoveRuleID() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("xattr-test-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let id1 = UUID()
        let id2 = UUID()
        #expect(ExtendedAttributes.appliedRuleIDs(at: url).isEmpty)

        try ExtendedAttributes.addAppliedRuleID(id1, at: url)
        try ExtendedAttributes.addAppliedRuleID(id2, at: url)
        #expect(ExtendedAttributes.appliedRuleIDs(at: url) == [id1, id2])

        try ExtendedAttributes.removeAppliedRuleID(id1, at: url)
        #expect(ExtendedAttributes.appliedRuleIDs(at: url) == [id2])

        try ExtendedAttributes.removeAppliedRuleID(id2, at: url)
        #expect(ExtendedAttributes.appliedRuleIDs(at: url).isEmpty)
        #expect(!ExtendedAttributes.hasAttribute(ExtendedAttributes.appliedRulesKey, at: url))
    }
}
