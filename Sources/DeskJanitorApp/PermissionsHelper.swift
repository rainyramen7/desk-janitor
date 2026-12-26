import AppKit
import Foundation

enum PermissionsHelper {
    static func hasFullDiskAccess() -> Bool {
        let trashPath = (NSHomeDirectory() as NSString).appendingPathComponent(".Trash")
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: trashPath)
            return true
        } catch {
            return false
        }
    }

    @MainActor
    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    static func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }
}
