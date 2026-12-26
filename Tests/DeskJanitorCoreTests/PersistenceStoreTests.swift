import Foundation
import Testing
@testable import DeskJanitorCore

@Suite("PersistenceStoreTests")
struct PersistenceStoreTests {
    @Test func defaultConfigWhenMissingStartsPausedWithThreeStarterRules() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PersistenceStore(baseDirectory: dir)

        let config = try store.loadConfig(homeDirectory: "/Users/tester")
        #expect(config.isPaused == true)
        #expect(config.sweepIntervalMinutes == 15)
        #expect(config.watchedFolders == ["/Users/tester/Desktop", "/Users/tester/Downloads"])
        #expect(config.rules.count == 3)
        #expect(config.rules[0].text == "Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}")
        #expect(config.rules[1].text == "Move PDFs older than 3 days to ~/Documents/PDFs/{YYYY-MM}")
        #expect(config.rules[2].text == "Move installers older than 7 days to Trash")
    }

    @Test func saveAndLoadConfigRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PersistenceStore(baseDirectory: dir)

        var config = AppConfig.defaultConfig(homeDirectory: "/Users/tester")
        config.isPaused = false
        config.sweepIntervalMinutes = 5
        try store.saveConfig(config)

        let reloaded = try store.loadConfig(homeDirectory: "/Users/tester")
        #expect(reloaded == config)
    }

    @Test func saveHistoryCapsAt500MostRecentRecords() throws {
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
        #expect(reloaded.count == 500)
        #expect(reloaded.first?.ruleSummary == "rule-549")
        #expect(reloaded.last?.ruleSummary == "rule-50")
    }
}
