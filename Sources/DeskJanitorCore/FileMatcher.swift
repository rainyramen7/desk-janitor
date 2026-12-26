import Foundation

public struct FileMetadata: Equatable, Sendable {
    public let url: URL
    public let watchedFolderURL: URL
    public let isDirectory: Bool
    public let isHidden: Bool
    public let creationDate: Date
    public let modificationDate: Date
    public let isScreenCaptureXattr: Bool
    public let appliedRuleIDs: Set<UUID>

    public init(
        url: URL,
        watchedFolderURL: URL,
        isDirectory: Bool,
        isHidden: Bool,
        creationDate: Date,
        modificationDate: Date,
        isScreenCaptureXattr: Bool,
        appliedRuleIDs: Set<UUID>
    ) {
        self.url = url
        self.watchedFolderURL = watchedFolderURL
        self.isDirectory = isDirectory
        self.isHidden = isHidden
        self.creationDate = creationDate
        self.modificationDate = modificationDate
        self.isScreenCaptureXattr = isScreenCaptureXattr
        self.appliedRuleIDs = appliedRuleIDs
    }
}

public enum FileMatcher {
    public static let settleInterval: TimeInterval = 10
    public static let ignoredExtensions: Set<String> = ["download", "crdownload", "part", "tmp"]

    private static let screenshotImageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic"]
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "gif", "tiff"]
    private static let installerExtensions: Set<String> = ["dmg", "pkg"]
    private static let archiveExtensions: Set<String> = ["zip", "tar", "gz", "tgz", "7z", "rar"]
    private static let videoExtensions: Set<String> = ["mov", "mp4", "mkv"]

    public static func isEligible(_ file: FileMetadata, now: Date = Date()) -> Bool {
        if file.isDirectory { return false }
        let filename = file.url.lastPathComponent
        if file.isHidden || filename.hasPrefix(".") { return false }
        let ext = file.url.pathExtension.lowercased()
        if ignoredExtensions.contains(ext) { return false }
        if now.timeIntervalSince(file.modificationDate) < settleInterval { return false }
        return true
    }

    public static func matches(file: FileMetadata, ruleId: UUID, spec: RuleSpec, now: Date = Date()) -> Bool {
        if file.appliedRuleIDs.contains(ruleId) {
            return false
        }
        guard matchesKind(file: file, kind: spec.target) else {
            return false
        }
        for condition in spec.conditions {
            guard matchesCondition(file: file, condition: condition, now: now) else {
                return false
            }
        }
        return true
    }

    public static func matchesKind(file: FileMetadata, kind: FileKind) -> Bool {
        let ext = file.url.pathExtension.lowercased()
        let filename = file.url.lastPathComponent
        switch kind {
        case .screenshots:
            if file.isScreenCaptureXattr {
                return true
            }
            guard screenshotImageExtensions.contains(ext) else { return false }
            let lower = filename.lowercased()
            return lower.hasPrefix("screenshot ") || lower.hasPrefix("screen shot ")
        case .pdfs:
            return ext == "pdf"
        case .installers:
            return installerExtensions.contains(ext)
        case .images:
            return imageExtensions.contains(ext)
        case .archives:
            return archiveExtensions.contains(ext)
        case .videos:
            return videoExtensions.contains(ext)
        case .anyFile:
            return true
        case .extensions(let exts):
            return exts.contains(ext)
        }
    }

    public static func matchesCondition(file: FileMetadata, condition: RuleCondition, now: Date) -> Bool {
        switch condition {
        case .folderScope(let scope):
            let scopeLower = scope.lowercased()
            let folderName = file.watchedFolderURL.lastPathComponent.lowercased()
            let folderPath = file.watchedFolderURL.path.lowercased()
            return folderName == scopeLower || folderPath.hasSuffix("/\(scopeLower)") || folderPath == scopeLower
        case .olderThan(let interval):
            return now.timeIntervalSince(file.modificationDate) >= interval
        case .filenameGlob(let pattern):
            return matchesGlob(file.url.lastPathComponent, pattern: pattern)
        case .filenameContains(let needle):
            return file.url.lastPathComponent.localizedCaseInsensitiveContains(needle)
        }
    }

    public static func expandTokens(
        _ template: String,
        for file: FileMetadata,
        homeDirectory: String = NSHomeDirectory(),
        timeZone: TimeZone = .current
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = file.creationDate
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let yyyy = String(format: "%04d", comps.year ?? 1970)
        let mm = String(format: "%02d", comps.month ?? 1)
        let dd = String(format: "%02d", comps.day ?? 1)

        let ext = file.url.pathExtension
        let stem = ext.isEmpty
            ? file.url.lastPathComponent
            : file.url.deletingPathExtension().lastPathComponent

        var result = template
        if result == "~" {
            result = homeDirectory
        } else if result.hasPrefix("~/") {
            let base = homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
            result = base + String(result.dropFirst())
        }

        result = result
            .replacingOccurrences(of: "{YYYY-MM-DD}", with: "\(yyyy)-\(mm)-\(dd)")
            .replacingOccurrences(of: "{YYYY-MM}", with: "\(yyyy)-\(mm)")
            .replacingOccurrences(of: "{YYYY}", with: yyyy)
            .replacingOccurrences(of: "{MM}", with: mm)
            .replacingOccurrences(of: "{DD}", with: dd)
            .replacingOccurrences(of: "{name}", with: stem)
            .replacingOccurrences(of: "{ext}", with: ext)

        return result
    }

    public static func matchesGlob(_ text: String, pattern: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*")
            .replacingOccurrences(of: "\\?", with: ".")
        let regexPattern = "^\(escaped)$"
        guard let regex = try? NSRegularExpression(pattern: regexPattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}
