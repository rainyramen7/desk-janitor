import Foundation

public enum FileKind: Codable, Equatable, Sendable {
    case screenshots
    case pdfs
    case installers
    case images
    case archives
    case videos
    case anyFile
    case extensions([String])

    public var displayName: String {
        switch self {
        case .screenshots: return "Screenshots"
        case .pdfs: return "PDFs"
        case .installers: return "Installers"
        case .images: return "Images"
        case .archives: return "Archives"
        case .videos: return "Videos"
        case .anyFile: return "Files"
        case .extensions(let exts):
            return exts.map { ".\($0)" }.joined(separator: ", ") + " files"
        }
    }
}

public enum RuleCondition: Codable, Equatable, Sendable {
    case folderScope(String)
    case olderThan(TimeInterval)
    case filenameGlob(String)
    case filenameContains(String)
}

public enum RuleAction: Codable, Equatable, Sendable {
    case move(destination: String)
    case trash
    case rename(pattern: String)
    case moveAndRename(destination: String, pattern: String)

    public var actionType: ActionType {
        switch self {
        case .move: return .move
        case .trash: return .trash
        case .rename: return .rename
        case .moveAndRename: return .moveAndRename
        }
    }
}

public struct RuleSpec: Equatable, Sendable {
    public let target: FileKind
    public let conditions: [RuleCondition]
    public let action: RuleAction

    public init(target: FileKind, conditions: [RuleCondition], action: RuleAction) {
        self.target = target
        self.conditions = conditions
        self.action = action
    }
}

public struct UserRule: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    public var isEnabled: Bool

    public init(id: UUID = UUID(), text: String, isEnabled: Bool = true) {
        self.id = id
        self.text = text
        self.isEnabled = isEnabled
    }
}

public struct AppConfig: Codable, Equatable, Sendable {
    public var watchedFolders: [String]
    public var rules: [UserRule]
    public var isPaused: Bool
    public var sweepIntervalMinutes: Int

    public init(
        watchedFolders: [String],
        rules: [UserRule],
        isPaused: Bool,
        sweepIntervalMinutes: Int
    ) {
        self.watchedFolders = watchedFolders
        self.rules = rules
        self.isPaused = isPaused
        self.sweepIntervalMinutes = sweepIntervalMinutes
    }

    public static func defaultConfig(homeDirectory: String = NSHomeDirectory()) -> AppConfig {
        let base = homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
        return AppConfig(
            watchedFolders: [
                "\(base)/Desktop",
                "\(base)/Downloads"
            ],
            rules: [
                UserRule(text: "Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}"),
                UserRule(text: "Move PDFs older than 3 days to ~/Documents/PDFs/{YYYY-MM}"),
                UserRule(text: "Move installers older than 7 days to Trash")
            ],
            isPaused: true,
            sweepIntervalMinutes: 15
        )
    }
}

public enum ActionType: String, Codable, Equatable, Sendable {
    case move
    case rename
    case moveAndRename
    case trash
}

public enum ActionStatus: String, Codable, Equatable, Sendable {
    case applied
    case undone
}

public struct PlannedAction: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let ruleId: UUID
    public let ruleSummary: String
    public let actionType: ActionType
    public let sourcePath: String
    public let destinationPath: String?

    public init(
        id: UUID = UUID(),
        ruleId: UUID,
        ruleSummary: String,
        actionType: ActionType,
        sourcePath: String,
        destinationPath: String?
    ) {
        self.id = id
        self.ruleId = ruleId
        self.ruleSummary = ruleSummary
        self.actionType = actionType
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
    }
}

public struct ActionRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let batchId: UUID
    public let timestamp: Date
    public let ruleId: UUID
    public let ruleSummary: String
    public let actionType: ActionType
    public let sourcePath: String
    public let destinationPath: String
    public var status: ActionStatus

    public init(
        id: UUID = UUID(),
        batchId: UUID,
        timestamp: Date,
        ruleId: UUID,
        ruleSummary: String,
        actionType: ActionType,
        sourcePath: String,
        destinationPath: String,
        status: ActionStatus
    ) {
        self.id = id
        self.batchId = batchId
        self.timestamp = timestamp
        self.ruleId = ruleId
        self.ruleSummary = ruleSummary
        self.actionType = actionType
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.status = status
    }
}

public struct ActionFailure: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sourcePath: String
    public let message: String

    public init(id: UUID = UUID(), sourcePath: String, message: String) {
        self.id = id
        self.sourcePath = sourcePath
        self.message = message
    }
}

public struct ExecutionResult: Equatable, Sendable {
    public let batchId: UUID
    public let applied: [ActionRecord]
    public let errors: [ActionFailure]

    public init(batchId: UUID, applied: [ActionRecord], errors: [ActionFailure]) {
        self.batchId = batchId
        self.applied = applied
        self.errors = errors
    }
}

public enum UndoError: Error, Equatable, LocalizedError, Sendable {
    case recordNotFound
    case alreadyUndone
    case destinationMissing(String)
    case sourceOccupied(String)
    case fullDiskAccessRequired(trashPath: String)
    case ioFailure(String)

    public var errorDescription: String? {
        switch self {
        case .recordNotFound:
            return "Undo record could not be found."
        case .alreadyUndone:
            return "This action has already been undone."
        case .destinationMissing(let path):
            return "Could not find the file at \(path). It may have been moved or permanently deleted."
        case .sourceOccupied(let path):
            return "Cannot restore because a file already exists at \(path)."
        case .fullDiskAccessRequired:
            return "Full Disk Access is required to move items back out of Trash. Grant it in System Settings or reveal the file in Trash."
        case .ioFailure(let message):
            return "Undo failed: \(message)"
        }
    }
}
