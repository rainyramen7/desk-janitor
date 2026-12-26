import DeskJanitorCore
import SwiftUI

struct RulesSettingsView: View {
    @Bindable var viewModel: JanitorViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                watchedFoldersSection
                Divider()
                rulesSection
                Divider()
                cadenceAndPermissionsSection
            }
            .padding(20)
        }
        .frame(minWidth: 620, minHeight: 520)
        .onAppear {
            viewModel.refreshFDAStatus()
        }
    }

    private var watchedFoldersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Watched Folders")
                    .font(.headline)
                Spacer()
                Button("Add Folder…") {
                    viewModel.addFolder()
                }
                .controlSize(.small)
            }

            if viewModel.config.watchedFolders.isEmpty {
                Text("No folders watched.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(viewModel.config.watchedFolders, id: \.self) { folder in
                        HStack {
                            Image(systemName: "folder")
                                .foregroundStyle(.secondary)
                            Text(abbreviateHome(folder))
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                viewModel.removeFolder(path: folder)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Plain-English Rules")
                        .font(.headline)
                    Text("Evaluated top-to-bottom; first matching rule wins.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Add Rule") {
                    viewModel.addRule()
                }
                .controlSize(.small)
            }

            VStack(spacing: 10) {
                ForEach($viewModel.config.rules) { $rule in
                    ruleRow(rule: $rule)
                }
            }
        }
    }

    private func ruleRow(rule: Binding<UserRule>) -> some View {
        let parseResult = RuleParser.parse(rule.wrappedValue.text)
        let ruleId = rule.wrappedValue.id
        let index = viewModel.config.rules.firstIndex(where: { $0.id == ruleId }) ?? 0

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Toggle("", isOn: rule.isEnabled)
                    .labelsHidden()
                    .onChange(of: rule.wrappedValue.isEnabled) { _, _ in
                        viewModel.saveConfig()
                    }

                TextField("e.g. Move screenshots older than 1 day to ~/Pictures/Screenshots/{YYYY-MM}", text: rule.text)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: rule.wrappedValue.text) { _, _ in
                        viewModel.saveConfig()
                    }

                Button {
                    viewModel.moveRule(id: ruleId, offset: -1)
                } label: {
                    Image(systemName: "arrow.up")
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)

                Button {
                    viewModel.moveRule(id: ruleId, offset: 1)
                } label: {
                    Image(systemName: "arrow.down")
                }
                .buttonStyle(.borderless)
                .disabled(index >= viewModel.config.rules.count - 1)

                Button {
                    viewModel.deleteRule(id: ruleId)
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            }

            HStack(spacing: 6) {
                switch parseResult {
                case .success(let spec):
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                    Text(spec.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .failure(let error):
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                    Text(error.localizedDescription)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(.leading, 26)
        }
        .padding(10)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private var cadenceAndPermissionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Schedule, Permissions & Config")
                .font(.headline)

            HStack {
                Text("Periodic sweep interval:")
                    .font(.callout)
                Picker("", selection: $viewModel.config.sweepIntervalMinutes) {
                    Text("Every 5 minutes").tag(5)
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                    Text("Every 60 minutes").tag(60)
                }
                .labelsHidden()
                .frame(width: 160)
                .onChange(of: viewModel.config.sweepIntervalMinutes) { _, _ in
                    viewModel.saveConfig()
                }
                Spacer()
            }

            HStack(spacing: 8) {
                Image(systemName: viewModel.hasFullDiskAccess ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .foregroundStyle(viewModel.hasFullDiskAccess ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.hasFullDiskAccess ? "Full Disk Access: Granted" : "Full Disk Access: Not Granted")
                        .font(.callout.weight(.medium))
                    Text("Required for one-click Undo of items moved to macOS Trash.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !viewModel.hasFullDiskAccess {
                    Button("Open System Settings") {
                        viewModel.openFullDiskAccessSettings()
                    }
                    .controlSize(.small)
                }
                Button("Refresh") {
                    viewModel.refreshFDAStatus()
                }
                .controlSize(.small)
            }
            .padding(10)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Button("Reveal Config in Finder") {
                    viewModel.revealConfigInFinder()
                }
                .controlSize(.small)
                Text("Copy config.json to sync rules with your work Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private func abbreviateHome(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }
}
