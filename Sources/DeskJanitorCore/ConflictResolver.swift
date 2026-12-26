import Foundation

public enum ConflictResolver {
    public static func resolveUniqueDestination(for targetURL: URL, exists: (URL) -> Bool) -> URL {
        if !exists(targetURL) {
            return targetURL
        }

        let directory = targetURL.deletingLastPathComponent()
        let ext = targetURL.pathExtension
        let stem = ext.isEmpty
            ? targetURL.lastPathComponent
            : targetURL.deletingPathExtension().lastPathComponent

        var counter = 2
        while true {
            let candidateName = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            let candidateURL = directory.appendingPathComponent(candidateName)
            if !exists(candidateURL) {
                return candidateURL
            }
            counter += 1
        }
    }
}
