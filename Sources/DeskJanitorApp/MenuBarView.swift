import AppKit
import DeskJanitorCore
import SwiftUI

struct MenuBarView: View {
    @Bindable var viewModel: JanitorViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection
            Divider()

            if let error = viewModel.errorBanner {
                errorBannerView(message: error)
            }

            if let preview = viewModel.dryRunPreview {
                dryRunPreviewSection(planned: preview)
                Divider()
            }

            activitySection
            Divider()
            footerSection
        }
        .padding(12)
        .frame(width: 390)
    }

    private var headerSection: some View {
        HStack {
            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.config.isPaused ? Color.orange : Color.green)
                    .frame(width: 8, height: 8)
                Text(viewModel.config.isPaused ? "Paused" : "Watching")
                    .font(.headline)
            }

            Spacer()

            Button(viewModel.config.isPaused ? "Resume" : "Pause") {
                viewModel.togglePaused()
            }
            .controlSize(.small)

            Button("Dry Run") {
                viewModel.runDryRun()
            }
            .controlSize(.small)

            Button("Run Now") {
                viewModel.runNow()
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
        }
    }

    private func errorBannerView(message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                Text(message)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button {
                    viewModel.clearError()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
            }

            if viewModel.fdaBlockedTrashPath != nil {
                HStack(spacing: 8) {
                    Button("Open Full Disk Access") {
                        viewModel.openFullDiskAccessSettings()
                    }
                    .controlSize(.small)

                    Button("Reveal in Trash") {
                        viewModel.revealBlockedTrashItem()
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(8)
        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }

    private func dryRunPreviewSection(planned: [PlannedAction]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Dry Run Preview (\(planned.count))")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Dismiss") {
                    viewModel.dismissDryRun()
                }
                .controlSize(.small)
                .buttonStyle(.plain)
            }

            if planned.isEmpty {
                Text("No files match your enabled rules right now.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(planned) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(URL(fileURLWithPath: item.sourcePath).lastPathComponent)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Text("→ \(formattedDestination(item.destinationPath, actionType: item.actionType))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxHeight: 140)

                Button("Run These \(planned.count) Action\(planned.count == 1 ? "" : "s")") {
                    viewModel.executeDryRun()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(8)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent Activity")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if viewModel.latestAppliedBatchId != nil {
                    Button("Undo Last Run (\(viewModel.latestAppliedBatchCount))") {
                        viewModel.undoLastRun()
                    }
                    .controlSize(.small)
                }
            }

            if viewModel.history.isEmpty {
                Text("No files moved yet. Try Dry Run to preview your rules.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(viewModel.history.prefix(30)) { record in
                            activityRow(record)
                        }
                    }
                }
                .frame(maxHeight: 240)
            }
        }
    }

    private func activityRow(_ record: ActionRecord) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(URL(fileURLWithPath: record.sourcePath).lastPathComponent)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .strikethrough(record.status == .undone)
                    .foregroundStyle(record.status == .undone ? .secondary : .primary)

                Text("→ \(formattedDestination(record.destinationPath, actionType: record.actionType))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(record.timestamp, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            if record.status == .applied {
                Button("Undo") {
                    viewModel.undo(record: record)
                }
                .controlSize(.mini)
            } else {
                Text("Undone")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15), in: Capsule())
            }
        }
        .padding(.vertical, 2)
    }

    private var footerSection: some View {
        HStack {
            Button("Rules & Settings…") {
                openWindow(id: "settings")
                NSApp.activate(ignoringOtherApps: true)
            }
            .buttonStyle(.plain)
            .font(.caption)

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func formattedDestination(_ path: String?, actionType: ActionType) -> String {
        if actionType == .trash {
            return "Trash"
        }
        guard let path else { return "Trash" }
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }
}
