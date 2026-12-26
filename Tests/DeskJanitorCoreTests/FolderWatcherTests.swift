import Foundation
import Testing
@testable import DeskJanitorCore

@Suite("FolderWatcherTests")
struct FolderWatcherTests {
    @Test func debouncesMultipleFileEventsIntoSingleTrigger() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dj-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func increment() {
                lock.lock()
                value += 1
                lock.unlock()
            }
            var count: Int {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
        }

        let counter = Counter()
        let watcher = FolderWatcher(debounceSeconds: 0.25) {
            counter.increment()
        }
        watcher.start(folders: [dir], sweepIntervalMinutes: 60)
        defer { watcher.stop() }

        try Data("1".utf8).write(to: dir.appendingPathComponent("a.txt"))
        try Data("2".utf8).write(to: dir.appendingPathComponent("b.txt"))

        try await Task.sleep(for: .milliseconds(600))
        #expect(counter.count == 1)
    }
}
