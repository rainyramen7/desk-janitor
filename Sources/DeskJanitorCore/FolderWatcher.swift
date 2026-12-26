import Darwin
import Foundation

public final class FolderWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.deskjanitor.folder-watcher", qos: .utility)
    private let debounceSeconds: TimeInterval
    private let onTrigger: @Sendable () -> Void

    private var fileSources: [DispatchSourceFileSystemObject] = []
    private var periodicTimer: DispatchSourceTimer?
    private var pendingDebounce: DispatchWorkItem?

    public init(debounceSeconds: TimeInterval = 2.0, onTrigger: @escaping @Sendable () -> Void) {
        self.debounceSeconds = debounceSeconds
        self.onTrigger = onTrigger
    }

    deinit {
        stopLocked()
    }

    public func start(folders: [URL], sweepIntervalMinutes: Int) {
        queue.sync {
            stopLocked()

            for folder in folders {
                let fd = open(folder.path, O_EVTONLY)
                guard fd >= 0 else { continue }

                let source = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: fd,
                    eventMask: [.write, .rename, .extend],
                    queue: queue
                )
                source.setEventHandler { [weak self] in
                    self?.scheduleDebouncedTriggerLocked()
                }
                source.setCancelHandler {
                    close(fd)
                }
                source.resume()
                fileSources.append(source)
            }

            let intervalSeconds = max(1, sweepIntervalMinutes) * 60
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(
                deadline: .now() + .seconds(intervalSeconds),
                repeating: .seconds(intervalSeconds),
                leeway: .seconds(5)
            )
            timer.setEventHandler { [weak self] in
                self?.onTrigger()
            }
            timer.resume()
            periodicTimer = timer
        }
    }

    public func stop() {
        queue.sync {
            stopLocked()
        }
    }

    private func scheduleDebouncedTriggerLocked() {
        pendingDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.onTrigger()
        }
        pendingDebounce = work
        queue.asyncAfter(deadline: .now() + debounceSeconds, execute: work)
    }

    private func stopLocked() {
        pendingDebounce?.cancel()
        pendingDebounce = nil

        for source in fileSources {
            source.cancel()
        }
        fileSources.removeAll()

        periodicTimer?.cancel()
        periodicTimer = nil
    }
}
