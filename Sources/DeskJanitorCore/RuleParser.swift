import Foundation

public enum RuleParseError: Error, Equatable, LocalizedError, Sendable {
    case empty
    case unknownAction(String)
    case missingDestination
    case missingRenamePattern
    case unknownTarget(String)
    case invalidCondition(String)

    public var errorDescription: String? {
        switch self {
        case .empty:
            return "Rule is empty."
        case .unknownAction(let verb):
            return "Expected rule to start with Move, Archive, Rename, or Trash (got '\(verb)')."
        case .missingDestination:
            return "Missing destination after 'to'."
        case .missingRenamePattern:
            return "Missing filename pattern after 'rename to'."
        case .unknownTarget(let text):
            return "Could not understand file type in '\(text)'. Try screenshots, PDFs, installers, images, archives, videos, files, or .ext."
        case .invalidCondition(let text):
            return "Could not understand filter '\(text)'. Try 'in Desktop', 'older than 1 day', 'named \"*foo*\"', or 'containing \"bar\"'."
        }
    }
}

public enum RuleParser {
    private enum LeadingVerb {
        case move
        case trash
        case rename
    }

    public static func parse(_ rawText: String) -> Result<RuleSpec, RuleParseError> {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }

        // 1. Parse leading verb
        let (verb, afterVerb): (LeadingVerb, String)
        if let rest = stripLeadingWord("move", from: trimmed) ?? stripLeadingWord("archive", from: trimmed) {
            (verb, afterVerb) = (.move, rest)
        } else if let rest = stripLeadingWord("trash", from: trimmed) {
            (verb, afterVerb) = (.trash, rest)
        } else if let rest = stripLeadingWord("rename", from: trimmed) {
            (verb, afterVerb) = (.rename, rest)
        } else {
            let firstWord = trimmed.split(separator: " ", maxSplits: 1).first.map(String.init) ?? trimmed
            return .failure(.unknownAction(firstWord))
        }

        // 2. Split action clause from target+conditions clause
        let bodyText: String
        let action: RuleAction

        switch verb {
        case .trash:
            bodyText = afterVerb
            action = .trash

        case .rename:
            guard let (lhs, rhs) = splitOnLastKeyword(" to ", in: afterVerb) else {
                return .failure(.missingRenamePattern)
            }
            let pattern = unquote(rhs.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !pattern.isEmpty else { return .failure(.missingRenamePattern) }
            bodyText = lhs
            action = .rename(pattern: pattern)

        case .move:
            // Check for optional trailing "and rename to <pattern>"
            let movePart: String
            var renamePattern: String?
            if let (beforeRename, patternRaw) = splitOnLastKeyword(" and rename to ", in: afterVerb) {
                let pattern = unquote(patternRaw.trimmingCharacters(in: .whitespacesAndNewlines))
                guard !pattern.isEmpty else { return .failure(.missingRenamePattern) }
                movePart = beforeRename
                renamePattern = pattern
            } else {
                movePart = afterVerb
            }

            guard let (lhs, rhs) = splitOnLastKeyword(" to ", in: movePart) else {
                return .failure(.missingDestination)
            }
            let dest = unquote(rhs.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !dest.isEmpty else { return .failure(.missingDestination) }
            bodyText = lhs

            if dest.lowercased() == "trash" {
                guard renamePattern == nil else {
                    return .failure(.invalidCondition("cannot combine Trash with rename"))
                }
                action = .trash
            } else if let pattern = renamePattern {
                action = .moveAndRename(destination: dest, pattern: pattern)
            } else {
                action = .move(destination: dest)
            }
        }

        // 3. Parse target (file kind) at the start of bodyText
        let trimmedBody = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty else {
            return .failure(.unknownTarget(trimmedBody))
        }

        guard let (target, conditionsText) = parseTarget(from: trimmedBody) else {
            return .failure(.unknownTarget(trimmedBody))
        }

        // 4. Parse zero or more conditions from conditionsText
        switch parseConditions(from: conditionsText) {
        case .failure(let error):
            return .failure(error)
        case .success(let conditions):
            return .success(RuleSpec(target: target, conditions: conditions, action: action))
        }
    }

    // MARK: - Target Parsing

    private static func parseTarget(from text: String) -> (FileKind, String)? {
        // Check named kinds first
        let namedKinds: [(String, FileKind)] = [
            ("screenshots", .screenshots),
            ("screenshot", .screenshots),
            ("pdfs", .pdfs),
            ("pdf", .pdfs),
            ("installers", .installers),
            ("installer", .installers),
            ("images", .images),
            ("image", .images),
            ("archives", .archives),
            ("archive", .archives),
            ("videos", .videos),
            ("video", .videos),
            ("files", .anyFile),
            ("file", .anyFile)
        ]

        for (keyword, kind) in namedKinds {
            if let rest = stripLeadingWord(keyword, from: text) {
                return (kind, rest)
            }
        }

        // Check leading extension tokens like ".log files" or ".csv, .tsv files"
        if text.hasPrefix(".") {
            var remaining = text[...]
            var exts: [String] = []

            while !remaining.isEmpty {
                remaining = remaining.drop(while: { $0 == " " || $0 == "," })
                guard remaining.hasPrefix(".") else { break }
                let afterDot = remaining.dropFirst()
                let extSlice = afterDot.prefix(while: { $0.isLetter || $0.isNumber })
                guard !extSlice.isEmpty else { break }
                exts.append(String(extSlice).lowercased())
                remaining = afterDot.dropFirst(extSlice.count)
                if remaining.hasPrefix(",") {
                    remaining = remaining.dropFirst()
                }
            }

            if !exts.isEmpty {
                var restStr = String(remaining).trimmingCharacters(in: .whitespaces)
                if let afterFiles = stripLeadingWord("files", from: restStr) ?? stripLeadingWord("file", from: restStr) {
                    restStr = afterFiles
                }
                return (.extensions(exts), restStr)
            }
        }

        return nil
    }

    // MARK: - Condition Parsing

    private static func parseConditions(from text: String) -> Result<[RuleCondition], RuleParseError> {
        var remaining = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var conditions: [RuleCondition] = []

        while !remaining.isEmpty {
            // Optional leading "and"
            if let afterAnd = stripLeadingWord("and", from: remaining) {
                remaining = afterAnd
                continue
            }

            // 1. "older than <N> <unit>"
            if let afterOlder = stripLeadingPhrase("older than", from: remaining) {
                let parts = afterOlder.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
                guard parts.count >= 2, let count = Double(parts[0]), count.isFinite, count > 0 else {
                    return .failure(.invalidCondition(remaining))
                }
                let unitRaw = String(parts[1]).lowercased()
                let multiplier: TimeInterval
                switch unitRaw {
                case "minute", "minutes", "min", "mins": multiplier = 60
                case "hour", "hours", "hr", "hrs": multiplier = 3_600
                case "day", "days": multiplier = 86_400
                case "week", "weeks": multiplier = 7 * 86_400
                default:
                    return .failure(.invalidCondition("older than \(parts[0]) \(parts[1])"))
                }
                let interval = count * multiplier
                let maxInterval: TimeInterval = 100 * 365 * 86_400
                guard interval.isFinite, interval <= maxInterval else {
                    return .failure(.invalidCondition("older than \(parts[0]) \(parts[1])"))
                }
                conditions.append(.olderThan(interval))
                remaining = parts.count == 3 ? String(parts[2]).trimmingCharacters(in: .whitespaces) : ""
                continue
            }

            // 2. "in <folder>" (quoted or single word)
            if let afterIn = stripLeadingWord("in", from: remaining) {
                guard let (folder, rest) = consumeQuotedOrWord(from: afterIn), !folder.isEmpty else {
                    return .failure(.invalidCondition(remaining))
                }
                conditions.append(.folderScope(folder))
                remaining = rest
                continue
            }

            // 3. "named <glob>"
            if let afterNamed = stripLeadingWord("named", from: remaining) {
                guard let (pattern, rest) = consumeQuotedOrWord(from: afterNamed), !pattern.isEmpty else {
                    return .failure(.invalidCondition(remaining))
                }
                conditions.append(.filenameGlob(pattern))
                remaining = rest
                continue
            }

            // 4. "containing <text>"
            if let afterContaining = stripLeadingWord("containing", from: remaining) {
                guard let (needle, rest) = consumeQuotedOrWord(from: afterContaining), !needle.isEmpty else {
                    return .failure(.invalidCondition(remaining))
                }
                conditions.append(.filenameContains(needle))
                remaining = rest
                continue
            }

            return .failure(.invalidCondition(remaining))
        }

        return .success(conditions)
    }

    // MARK: - String Helpers

    private static func stripLeadingWord(_ word: String, from text: String) -> String? {
        let lower = text.lowercased()
        let lowerWord = word.lowercased()
        guard lower.hasPrefix(lowerWord) else { return nil }
        let idx = text.index(text.startIndex, offsetBy: word.count)
        if idx == text.endIndex {
            return ""
        }
        guard text[idx].isWhitespace else { return nil }
        return String(text[idx...]).trimmingCharacters(in: .whitespaces)
    }

    private static func stripLeadingPhrase(_ phrase: String, from text: String) -> String? {
        let lower = text.lowercased()
        let lowerPhrase = phrase.lowercased()
        guard lower.hasPrefix(lowerPhrase) else { return nil }
        let idx = text.index(text.startIndex, offsetBy: phrase.count)
        if idx == text.endIndex {
            return ""
        }
        guard text[idx].isWhitespace else { return nil }
        return String(text[idx...]).trimmingCharacters(in: .whitespaces)
    }

    private static func splitOnLastKeyword(_ keyword: String, in text: String) -> (String, String)? {
        guard let range = text.range(of: keyword, options: [.backwards, .caseInsensitive]) else {
            return nil
        }
        let lhs = String(text[..<range.lowerBound])
        let rhs = String(text[range.upperBound...])
        return (lhs, rhs)
    }

    private static func consumeQuotedOrWord(from text: String) -> (String, String)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first else { return nil }
        if first == "\"" || first == "'" {
            let afterOpen = trimmed.index(after: trimmed.startIndex)
            guard let closeIdx = trimmed[afterOpen...].firstIndex(of: first) else { return nil }
            let value = String(trimmed[afterOpen..<closeIdx])
            let rest = String(trimmed[trimmed.index(after: closeIdx)...]).trimmingCharacters(in: .whitespaces)
            return (value, rest)
        } else {
            let parts = trimmed.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard let word = parts.first else { return nil }
            let rest = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
            return (String(word), rest)
        }
    }

    private static func unquote(_ text: String) -> String {
        if text.count >= 2, (text.hasPrefix("\"") && text.hasSuffix("\"")) || (text.hasPrefix("'") && text.hasSuffix("'")) {
            return String(text.dropFirst().dropLast())
        }
        return text
    }
}

public extension RuleSpec {
    var summary: String {
        var parts: [String] = [target.displayName]
        for condition in conditions {
            switch condition {
            case .folderScope(let folder):
                parts.append("in \(folder)")
            case .olderThan(let interval):
                parts.append("older than \(Self.formatDuration(interval))")
            case .filenameGlob(let glob):
                parts.append("named \"\(glob)\"")
            case .filenameContains(let needle):
                parts.append("containing \"\(needle)\"")
            }
        }
        let lhs = parts.joined(separator: " • ")
        switch action {
        case .move(let destination):
            return "\(lhs) → \(destination)"
        case .trash:
            return "\(lhs) → Trash"
        case .rename(let pattern):
            return "\(lhs) → rename to \(pattern)"
        case .moveAndRename(let destination, let pattern):
            return "\(lhs) → \(destination)/\(pattern)"
        }
    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0, seconds <= 100 * 365 * 86_400 else {
            return "invalid duration"
        }
        if seconds.truncatingRemainder(dividingBy: 7 * 86_400) == 0, seconds >= 7 * 86_400 {
            let w = Int(seconds / (7 * 86_400))
            return w == 1 ? "1 week" : "\(w) weeks"
        }
        if seconds.truncatingRemainder(dividingBy: 86_400) == 0, seconds >= 86_400 {
            let d = Int(seconds / 86_400)
            return d == 1 ? "1 day" : "\(d) days"
        }
        if seconds.truncatingRemainder(dividingBy: 3_600) == 0, seconds >= 3_600 {
            let h = Int(seconds / 3_600)
            return h == 1 ? "1 hour" : "\(h) hours"
        }
        let m = max(1, Int(seconds / 60))
        return m == 1 ? "1 minute" : "\(m) minutes"
    }
}
