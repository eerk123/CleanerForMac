import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = ScanViewModel()
    private let byteFormatter = ByteCountFormatter()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            stats
            status
            cleanupBar
            resultTabs
        }
        .padding(16)
        .frame(minWidth: 1060, minHeight: 680)
        .sheet(item: $viewModel.pendingTrashPreview) { preview in
            trashPreviewSheet(preview)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cleaner Duplicate Analyzer")
                .font(.title2.weight(.semibold))
            Text(viewModel.selectedFolder.path)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack(spacing: 10) {
                Button("Choose Folder") {
                    viewModel.chooseFolder()
                }

                Button("Quick Scan Home") {
                    viewModel.quickScanHome()
                }

                Button("Start Scan") {
                    viewModel.startScan()
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isScanning)

                Button("Scan System Junk") {
                    viewModel.scanSystemJunk()
                }
                .disabled(viewModel.isScanningJunk)

                Button("Scan Project Purge") {
                    viewModel.scanProjectArtifacts()
                }
                .disabled(viewModel.isScanningPurge)

                Button("Cancel") {
                    viewModel.cancelScan()
                }
                .disabled(!viewModel.isScanning && !viewModel.isScanningJunk && !viewModel.isScanningPurge)
            }
        }
    }

    private var stats: some View {
        HStack(spacing: 10) {
            statCard(title: "Scanned Files", value: "\(viewModel.scannedFileCount)")
            statCard(title: "Duplicate Groups", value: "\(viewModel.duplicateGroups.count)")
            statCard(title: "Duplicate Files", value: "\(viewModel.totalDuplicateFiles)")
            statCard(title: "Reclaimable", value: formatBytes(viewModel.totalDuplicateReclaimableBytes))
            statCard(title: "Total Scanned", value: formatBytes(viewModel.totalScannedBytes))
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 6) {
            if viewModel.isScanning || viewModel.isScanningJunk || viewModel.isScanningPurge {
                ProgressView()
                    .controlSize(.small)
            }

            Text(viewModel.statusText)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if viewModel.skippedFileCount > 0 {
                Text("Skipped \(viewModel.skippedFileCount) unreadable file(s).")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let action = viewModel.lastActionText {
                Text(action)
                    .font(.caption)
                    .foregroundStyle(.green)
            }

            if let error = viewModel.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var cleanupBar: some View {
        HStack(spacing: 10) {
            Button("Auto-select recommended duplicates") {
                viewModel.selectRecommendedDuplicates()
            }
            .disabled(viewModel.duplicateGroups.isEmpty)

            Button("Select all junk") {
                viewModel.selectRecommendedJunk()
            }
            .disabled(viewModel.systemJunkItems.isEmpty)

            Button("Select all (except recent)") {
                viewModel.selectAllPurgeExceptRecent()
            }
            .disabled(viewModel.projectArtifactItems.isEmpty)

            Button("Protect selected") {
                viewModel.protectSelectedPaths()
            }
            .disabled(!viewModel.hasSelectionToTrash)

            Spacer()

            Text("Selected reclaimable: \(formatBytes(viewModel.selectedReclaimableBytes))")
                .font(.subheadline.weight(.semibold))

            Button("Move Selected to Trash") {
                viewModel.prepareTrashPreview()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!viewModel.hasSelectionToTrash)
        }
    }

    private var resultTabs: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Results", selection: $viewModel.selectedTab) {
                ForEach(ScanViewModel.ResultTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)

            switch viewModel.selectedTab {
            case .duplicates:
                duplicateTab
            case .largeFiles:
                largeFilesTab
            case .largeFolders:
                largeFoldersTab
            case .systemJunk:
                systemJunkTab
            case .projectPurge:
                projectPurgeTab
            case .protected:
                protectedTab
            case .history:
                historyTab
            }
        }
    }

    private var duplicateTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search duplicates", text: $viewModel.duplicateSearchText)
                .textFieldStyle(.roundedBorder)

            Text("Showing \(viewModel.filteredDuplicateGroups.count) of \(viewModel.filteredDuplicateGroupCount) groups")
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                if viewModel.duplicateGroups.isEmpty {
                    Text("No duplicate groups yet.")
                        .foregroundStyle(.secondary)
                } else if viewModel.filteredDuplicateGroupCount == 0 {
                    Text("No matching duplicate groups.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.filteredDuplicateGroups) { group in
                        Section {
                            ForEach(group.files) { file in
                                DuplicateFileRow(
                                    file: file,
                                    isSelected: viewModel.selectedDuplicateFileIDs.contains(file.id),
                                    isRecent: viewModel.isRecent(file.modifiedAt),
                                    formattedSize: formatBytes(file.size),
                                    onToggle: {
                                        viewModel.toggleDuplicateSelection(file)
                                    },
                                    onReveal: {
                                        viewModel.revealInFinder(file.url)
                                    },
                                    onQuickLook: {
                                        viewModel.quickLook(file.url)
                                    }
                                )
                                .padding(.vertical, 2)
                            }
                        } header: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(group.files.count) files, each \(formatBytes(group.fileSize))")
                                Text("Can reclaim \(formatBytes(group.reclaimableBytes))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)

            if viewModel.hasMoreDuplicateGroups {
                Button("Show more") {
                    viewModel.showMoreDuplicateGroups()
                }
            }
        }
    }

    private var largeFilesTab: some View {
        List {
            if viewModel.largeFiles.isEmpty {
                Text("No large files yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.largeFiles) { file in
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            viewModel.toggleLargeFileSelection(file)
                        } label: {
                            Image(
                                systemName: viewModel.selectedLargeFilePaths.contains(file.id)
                                    ? "checkmark.circle.fill"
                                    : "circle"
                            )
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(file.url.lastPathComponent)
                                    .font(.headline)
                                Spacer()
                                itemActionButtons(for: file.url)
                                Text(formatBytes(file.size))
                                    .font(.subheadline.weight(.semibold))
                            }
                            Text(file.url.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            HStack(spacing: 6) {
                                Text(file.category.rawValue)
                                if let modified = file.modifiedAt {
                                    Text(modified.formatted(date: .abbreviated, time: .shortened))
                                }
                                if viewModel.isRecent(file.modifiedAt) {
                                    recentBadge
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .contextMenu {
                        itemContextMenu(for: file.url)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private var largeFoldersTab: some View {
        List {
            if viewModel.largeFolders.isEmpty {
                Text("No folder usage summary yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.largeFolders) { folder in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(folder.url.path)
                                .font(.headline)
                                .textSelection(.enabled)
                            Spacer()
                            itemActionButtons(for: folder.url)
                            Text(formatBytes(folder.totalBytes))
                                .font(.subheadline.weight(.semibold))
                        }
                        Text("\(folder.fileCount) files")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .contextMenu {
                        itemContextMenu(for: folder.url)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private var systemJunkTab: some View {
        List {
            if viewModel.systemJunkItems.isEmpty {
                Text("No system junk found yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.systemJunkItems) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            viewModel.toggleJunkSelection(item)
                        } label: {
                            Image(
                                systemName: viewModel.selectedJunkItemIDs.contains(item.id)
                                    ? "checkmark.circle.fill"
                                    : "circle"
                            )
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(item.displayName)
                                    .font(.headline)
                                Spacer()
                                itemActionButtons(for: item.url)
                                Text(formatBytes(item.sizeBytes))
                                    .font(.subheadline.weight(.semibold))
                            }
                            Text(item.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(item.url.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            Text("\(item.fileCount) files")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .contextMenu {
                        itemContextMenu(for: item.url)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private var projectPurgeTab: some View {
        List {
            if viewModel.projectArtifactItems.isEmpty {
                Text("No project artifacts found yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.projectArtifactItems) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            viewModel.togglePurgeSelection(item)
                        } label: {
                            Image(
                                systemName: viewModel.selectedPurgeItemIDs.contains(item.id)
                                    ? "checkmark.circle.fill"
                                    : "circle"
                            )
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(item.projectName)
                                    .font(.headline)
                                Text(item.kind.rawValue)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.regularMaterial, in: Capsule())
                                if item.isRecent {
                                    Text("Recent")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.12), in: Capsule())
                                }
                                Spacer()
                                itemActionButtons(for: item.url)
                                Text(formatBytes(item.sizeBytes))
                                    .font(.subheadline.weight(.semibold))
                            }

                            Text(item.url.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)

                            HStack(spacing: 6) {
                                Text("\(item.fileCount) files")
                                if let modified = item.lastModified {
                                    Text(modified.formatted(date: .abbreviated, time: .shortened))
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .contextMenu {
                        itemContextMenu(for: item.url)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private var historyTab: some View {
        List {
            if viewModel.operationHistory.isEmpty {
                Text("No operations yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.operationHistory) { entry in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.headline)
                            Spacer()
                            Text("\(entry.fileCount) files • \(formatBytes(entry.totalBytes))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if entry.isUndone {
                                Text("Undone")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.gray.opacity(0.15), in: Capsule())
                            } else {
                                Button("Undo") {
                                    viewModel.undoOperation(entry)
                                }
                                .buttonStyle(.bordered)
                            }
                        }

                        ForEach(entry.files, id: \.self) { file in
                            let originalURL = URL(fileURLWithPath: file.originalPath)
                            let originalExists = FileManager.default.fileExists(atPath: originalURL.path)
                            HStack(alignment: .top, spacing: 8) {
                                Text(file.originalPath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                                Spacer(minLength: 6)
                                itemActionButtons(for: originalURL, revealDisabled: !originalExists)
                            }
                            .contextMenu {
                                itemContextMenu(for: originalURL, revealDisabled: !originalExists)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.inset)
    }

    private var protectedTab: some View {
        List {
            if viewModel.whitelistPaths.isEmpty {
                Text("No extra protected paths yet. Select items and click Protect selected.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.whitelistPaths, id: \.path) { url in
                    HStack(alignment: .top, spacing: 10) {
                        Text(url.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(3)
                        Spacer()
                        itemActionButtons(for: url)
                        Button("Remove") {
                            viewModel.unprotectPath(url)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 2)
                    .contextMenu {
                        itemContextMenu(for: url)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private func itemActionButtons(for url: URL, revealDisabled: Bool = false) -> some View {
        HStack(spacing: 8) {
            Button {
                viewModel.quickLook(url)
            } label: {
                Image(systemName: "eye")
            }
            .buttonStyle(.plain)
            .help("Quick Look")

            Button {
                viewModel.revealInFinder(url)
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.plain)
            .help("Show in Finder")
            .disabled(revealDisabled)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func itemContextMenu(for url: URL, revealDisabled: Bool = false) -> some View {
        Button("Quick Look") {
            viewModel.quickLook(url)
        }

        Button("Show in Finder") {
            viewModel.revealInFinder(url)
        }
        .disabled(revealDisabled)
    }

    private func statCard(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private func formatBytes(_ bytes: Int) -> String {
        byteFormatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        byteFormatter.countStyle = .file
        return byteFormatter.string(fromByteCount: Int64(bytes))
    }

    private var recentBadge: some View {
        Text("Recent")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.orange.opacity(0.12), in: Capsule())
    }

    @ViewBuilder
    private func trashPreviewSheet(_ preview: ScanViewModel.TrashPreview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Confirm Move to Trash")
                .font(.title3.weight(.semibold))
            Text("\(preview.count) item(s) • \(formatBytes(preview.totalBytes))")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            List(preview.items.prefix(20)) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.path)
                        .font(.caption)
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Text(formatBytes(item.size))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 280)

            if preview.count > 20 {
                Text("Showing first 20 paths.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    viewModel.clearTrashPreview()
                }
                Button("Confirm") {
                    viewModel.moveSelectedToTrash()
                    viewModel.clearTrashPreview()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(minWidth: 760, minHeight: 480)
    }
}

private struct DuplicateFileRow: View {
    let file: DuplicateFile
    let isSelected: Bool
    let isRecent: Bool
    let formattedSize: String
    let onToggle: () -> Void
    let onReveal: () -> Void
    let onQuickLook: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(file.url.lastPathComponent)
                        .font(.headline)
                    Spacer()
                    HStack(spacing: 8) {
                        Button(action: onQuickLook) {
                            Image(systemName: "eye")
                        }
                        .buttonStyle(.plain)
                        .help("Quick Look")

                        Button(action: onReveal) {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.plain)
                        .help("Show in Finder")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Text(file.url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    Text(formattedSize)
                    if let modified = file.modifiedAt {
                        Text(modified.formatted(date: .abbreviated, time: .shortened))
                    }
                    if isRecent {
                        recentBadge
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .contextMenu {
            Button("Quick Look", action: onQuickLook)
            Button("Show in Finder", action: onReveal)
        }
    }

    private var recentBadge: some View {
        Text("Recent")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.orange.opacity(0.12), in: Capsule())
    }
}
