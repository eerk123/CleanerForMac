import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = ScanViewModel()
    private let byteFormatter = ByteCountFormatter()

    var body: some View {
        NavigationSplitView {
            List(selection: $viewModel.selectedTab) {
                ForEach(ScanViewModel.ResultTab.allCases) { tab in
                    Label(tab.rawValue, systemImage: tab.systemImage)
                        .tag(tab)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            detailColumn
        }
        .frame(minWidth: 1100, minHeight: 700)
        .toolbar { detailToolbar }
        .sheet(item: $viewModel.pendingTrashPreview) { preview in
            trashPreviewSheet(preview)
        }
    }

    @ViewBuilder
    private var detailColumn: some View {
        if #available(macOS 14.0, *) {
            detailBody
                .navigationTitle(viewModel.selectedTab.rawValue)
                .navigationSubtitle(viewModel.selectedFolder.path)
        } else {
            detailBody
                .navigationTitle(viewModel.selectedTab.rawValue)
        }
    }

    private var detailBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            statsStrip
            tabActionBar
            resultContent
            statusFooter
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var statsStrip: some View {
        HStack(spacing: 12) {
            statText(title: "Scanned", value: "\(viewModel.scannedFileCount)")
            statText(title: "Dup Groups", value: "\(viewModel.duplicateGroups.count)")
            statText(title: "Dup Files", value: "\(viewModel.totalDuplicateFiles)")
            statText(title: "Reclaimable", value: formatBytes(viewModel.totalDuplicateReclaimableBytes))
            statText(title: "Total", value: formatBytes(viewModel.totalScannedBytes))
            Spacer(minLength: 0)
        }
        .font(.caption)
    }

    @ViewBuilder
    private var tabActionBar: some View {
        switch viewModel.selectedTab {
        case .duplicates:
            HStack(spacing: 10) {
                TextField("Search duplicates", text: $viewModel.duplicateSearchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 280, maxWidth: 420)

                Text("Showing \(viewModel.filteredDuplicateGroups.count) of \(viewModel.filteredDuplicateGroupCount) groups")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    viewModel.selectRecommendedDuplicates()
                } label: {
                    Label("Auto-select recommended", systemImage: "wand.and.stars")
                }
                .disabled(viewModel.duplicateGroups.isEmpty)
                .help("Select recommended duplicate files")
            }

        case .systemJunk:
            HStack {
                Button {
                    viewModel.selectRecommendedJunk()
                } label: {
                    Label("Select all junk", systemImage: "checkmark.circle")
                }
                .disabled(viewModel.systemJunkItems.isEmpty)
                .help("Select all junk items")
                Spacer()
            }

        case .projectPurge:
            HStack {
                Button {
                    viewModel.selectAllPurgeExceptRecent()
                } label: {
                    Label("Select all (except recent)", systemImage: "checkmark.circle")
                }
                .disabled(viewModel.projectArtifactItems.isEmpty)
                .help("Select all project artifacts except recent")
                Spacer()
            }

        case .largeFiles, .largeFolders, .protected, .history:
            EmptyView()
        }
    }

    @ViewBuilder
    private var resultContent: some View {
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

    private var statusFooter: some View {
        VStack(alignment: .leading, spacing: 4) {
            if viewModel.isScanning || viewModel.isScanningJunk || viewModel.isScanningPurge
                || viewModel.isPerformingFileOperation {
                ProgressView()
                    .controlSize(.small)
            }

            HStack(spacing: 10) {
                Text(viewModel.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("Selected reclaimable: \(formatBytes(viewModel.selectedReclaimableBytes))")
                    .font(.caption.weight(.semibold))
            }

            HStack(spacing: 10) {
                if viewModel.skippedFileCount > 0 {
                    Text("Skipped \(viewModel.skippedFileCount) unreadable item(s).")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }

                if let action = viewModel.lastActionText {
                    Text(action)
                        .font(.caption2)
                        .foregroundStyle(.green)
                        .lineLimit(1)
                }

                if let error = viewModel.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
            }
        }
        .padding(.top, 2)
    }

    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        if shouldShowPathInToolbar {
            ToolbarItem(placement: .navigation) {
                Text(viewModel.selectedFolder.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(viewModel.selectedFolder.path)
            }
        }

        ToolbarItemGroup(placement: .automatic) {
            Button {
                viewModel.chooseFolder()
            } label: {
                Label("Choose Folder", systemImage: "folder")
            }
            .labelStyle(.iconOnly)
            .help("Choose Folder")

            Button {
                viewModel.startScan()
            } label: {
                Label("Start Scan", systemImage: "play.fill")
            }
            .labelStyle(.iconOnly)
            .help("Start Scan")
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.isScanning)

            Button {
                viewModel.scanSystemJunk()
            } label: {
                Label("Scan System Junk", systemImage: "internaldrive")
            }
            .labelStyle(.iconOnly)
            .help("Scan System Junk")
            .disabled(viewModel.isScanningJunk)

            Button {
                viewModel.scanProjectArtifacts()
            } label: {
                Label("Scan Project Purge", systemImage: "hammer")
            }
            .labelStyle(.iconOnly)
            .help("Scan Project Purge")
            .disabled(viewModel.isScanningPurge)

            Button {
                viewModel.cancelScan()
            } label: {
                Label("Cancel", systemImage: "xmark.circle")
            }
            .labelStyle(.iconOnly)
            .help("Cancel Scan")
            .disabled(!viewModel.isScanning && !viewModel.isScanningJunk && !viewModel.isScanningPurge)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                viewModel.protectSelectedPaths()
            } label: {
                Label("Protect selected", systemImage: "lock.shield")
            }
            .labelStyle(.iconOnly)
            .help("Protect selected paths")
            .disabled(!viewModel.hasSelectionToTrash)

            Button {
                viewModel.prepareTrashPreview()
            } label: {
                Label("Move to Trash", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .help("Move selected items to Trash")
            .buttonStyle(.borderedProminent)
            .disabled(!viewModel.hasSelectionToTrash || viewModel.isPerformingFileOperation)
        }
    }

    private var shouldShowPathInToolbar: Bool {
        if #available(macOS 14.0, *) {
            return false
        }
        return true
    }

    private var duplicateTab: some View {
        VStack(alignment: .leading, spacing: 8) {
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
                                    Task {
                                        await viewModel.undoOperation(entry)
                                    }
                                }
                                .buttonStyle(.bordered)
                                .disabled(viewModel.isPerformingFileOperation)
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

    private func statText(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
        }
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
                    viewModel.clearTrashPreview()
                    Task {
                        await viewModel.moveSelectedToTrash()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isPerformingFileOperation)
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
