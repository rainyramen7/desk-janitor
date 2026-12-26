import Darwin
import Foundation

public enum ExtendedAttributes {
    public static let screenCaptureKey = "com.apple.metadata:kMDItemIsScreenCapture"
    public static let appliedRulesKey = "com.deskjanitor.applied-rules"

    public static func hasAttribute(_ name: String, at url: URL) -> Bool {
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        return size >= 0
    }

    public static func readString(_ name: String, at url: URL) -> String? {
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        let readCount = getxattr(url.path, name, &buffer, size, 0, 0)
        guard readCount > 0 else { return nil }
        return String(bytes: buffer.prefix(readCount), encoding: .utf8)
    }

    public static func writeString(_ value: String, name: String, at url: URL) throws {
        let bytes = Array(value.utf8)
        let result = bytes.withUnsafeBytes { ptr in
            setxattr(url.path, name, ptr.baseAddress, ptr.count, 0, 0)
        }
        if result != 0 {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    public static func removeAttribute(_ name: String, at url: URL) throws {
        let result = removexattr(url.path, name, 0)
        if result != 0, errno != ENOATTR {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    public static func appliedRuleIDs(at url: URL) -> Set<UUID> {
        guard let raw = readString(appliedRulesKey, at: url) else { return [] }
        let ids = raw
            .split(separator: ",")
            .compactMap { UUID(uuidString: String($0).trimmingCharacters(in: .whitespaces)) }
        return Set(ids)
    }

    public static func addAppliedRuleID(_ id: UUID, at url: URL) throws {
        var ids = appliedRuleIDs(at: url)
        ids.insert(id)
        let encoded = ids.map(\.uuidString).sorted().joined(separator: ",")
        try writeString(encoded, name: appliedRulesKey, at: url)
    }

    public static func removeAppliedRuleID(_ id: UUID, at url: URL) throws {
        var ids = appliedRuleIDs(at: url)
        ids.remove(id)
        if ids.isEmpty {
            try removeAttribute(appliedRulesKey, at: url)
        } else {
            let encoded = ids.map(\.uuidString).sorted().joined(separator: ",")
            try writeString(encoded, name: appliedRulesKey, at: url)
        }
    }
}
