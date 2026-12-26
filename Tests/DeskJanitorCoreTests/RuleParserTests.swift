import Foundation
import Testing
@testable import DeskJanitorCore

@Suite("RuleParserTests")
struct RuleParserTests {
    @Test func parsesStarterRules() throws {
        let r1 = try RuleParser.parse("Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}").get()
        #expect(r1.target == .screenshots)
        #expect(r1.conditions == [.olderThan(86_400)])
        #expect(r1.action == .move(destination: "~/Pictures/Screenshots/{YYYY-MM}"))

        let r2 = try RuleParser.parse("Move PDFs older than 3 days to ~/Documents/PDFs/{YYYY-MM}").get()
        #expect(r2.target == .pdfs)
        #expect(r2.conditions == [.olderThan(3 * 86_400)])
        #expect(r2.action == .move(destination: "~/Documents/PDFs/{YYYY-MM}"))

        let r3 = try RuleParser.parse("Move installers older than 7 days to Trash").get()
        #expect(r3.target == .installers)
        #expect(r3.conditions == [.olderThan(7 * 86_400)])
        #expect(r3.action == .trash)
    }

    @Test func parsesTrashArchiveRenameAndCombinedActions() throws {
        let trash = try RuleParser.parse("Trash .log files in Downloads older than 12 hours").get()
        #expect(trash.target == .extensions(["log"]))
        #expect(trash.conditions == [.folderScope("Downloads"), .olderThan(12 * 3_600)])
        #expect(trash.action == .trash)

        let archive = try RuleParser.parse("Archive archives older than 2 weeks to ~/Downloads/Archive/{YYYY}").get()
        #expect(archive.target == .archives)
        #expect(archive.conditions == [.olderThan(14 * 86_400)])
        #expect(archive.action == .move(destination: "~/Downloads/Archive/{YYYY}"))

        let rename = try RuleParser.parse(#"Rename screenshots in Desktop containing "zoom" to {YYYY-MM-DD}_{name}.{ext}"#).get()
        #expect(rename.target == .screenshots)
        #expect(rename.conditions == [.folderScope("Desktop"), .filenameContains("zoom")])
        #expect(rename.action == .rename(pattern: "{YYYY-MM-DD}_{name}.{ext}"))

        let combined = try RuleParser.parse(#"Move PDFs named "*invoice*" to ~/Documents/Finance/{YYYY} and rename to {YYYY-MM-DD}_{name}.{ext}"#).get()
        #expect(combined.target == .pdfs)
        #expect(combined.conditions == [.filenameGlob("*invoice*")])
        #expect(combined.action == .moveAndRename(destination: "~/Documents/Finance/{YYYY}", pattern: "{YYYY-MM-DD}_{name}.{ext}"))
    }

    @Test func rejectsEmptyOrAmbiguousRulesWithClearError() {
        for bad in ["", "   ", "Organize my desktop nicely", "Move screenshots to", "Rename PDFs", "Move screenshots with magic to ~/Desktop/X"] {
            let result = RuleParser.parse(bad)
            if case .success(let spec) = result {
                Issue.record("Expected parse error for '\(bad)', got \(spec)")
            }
        }
    }

    @Test func summaryIsHumanReadable() throws {
        let spec = try RuleParser.parse("Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}").get()
        #expect(spec.summary == "Screenshots • older than 1 day → ~/Pictures/Screenshots/{YYYY-MM}")
    }

    @Test func rejectsNonFiniteAndHugeAgesWithoutCrashing() {
        for bad in [
            "Move screenshots older than inf days to ~/Pictures",
            "Move screenshots older than nan days to ~/Pictures",
            "Move screenshots older than 1e30 days to ~/Pictures"
        ] {
            let result = RuleParser.parse(bad)
            if case .success(let spec) = result {
                Issue.record("Expected parse error for '\(bad)', got \(spec)")
            }
        }
    }

    @Test func handlesUnicodeCaseExpansionInSplitOnLastKeyword() throws {
        // Capital Turkish dotted I (İ) expands in UTF-8 when lowercased
        let spec = try RuleParser.parse("Move PDFs containing \"İstanbul\" to ~/Documents/İstanbul").get()
        #expect(spec.target == .pdfs)
        #expect(spec.conditions == [.filenameContains("İstanbul")])
        #expect(spec.action == .move(destination: "~/Documents/İstanbul"))
    }
}
