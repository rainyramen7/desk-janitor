import Foundation

public final class PersistenceStore: Sendable {
    public static let maxHistoryRecords = 500

    public let baseDirectory: URL
    public var configURL: URL { baseDirectory.appendingPathComponent("config.json") }
    public var historyURL: URL { baseDirectory.appendingPathComponent("history.json") }

    public init(baseDirectory: URL = PersistenceStore.defaultBaseDirectory()) {
        self.baseDirectory = baseDirectory
    }

    public static func defaultBaseDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("DeskJanitor", isDirectory: true)
    }

    public func loadConfig(homeDirectory: String = NSHomeDirectory()) throws -> AppConfig {
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            return AppConfig.defaultConfig(homeDirectory: homeDirectory)
        }
        let data = try Data(contentsOf: configURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AppConfig.self, from: data)
    }

    public func saveConfig(_ config: AppConfig) throws {
        try ensureBaseDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(config)
        try data.write(to: configURL, options: .atomic)
    }

    public func loadHistory() throws -> [ActionRecord] {
        guard FileManager.default.fileExists(atPath: historyURL.path) else {
            return []
        }
        let data = try Data(contentsOf: historyURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([ActionRecord].self, from: data)
    }

    public func saveHistory(_ records: [ActionRecord]) throws {
        try ensureBaseDirectory()
        let sorted = records.sorted { $0.timestamp > $1.timestamp }
        let capped = Array(sorted.prefix(Self.maxHistoryRecords))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(capped)
        try data.write(to: historyURL, options: .atomic)
    }

    private func ensureBaseDirectory() throws {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
    }
}
