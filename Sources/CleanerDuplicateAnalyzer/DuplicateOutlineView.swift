import AppKit
import SwiftUI

struct DuplicateOutlineView: NSViewRepresentable {
    let groups: [DuplicateGroup]
    let selectedIDs: Set<UUID>
    let isRecent: (Date?) -> Bool
    let onToggle: (DuplicateFile) -> Void
    let onReveal: (URL) -> Void
    let onQuickLook: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let outlineView = NSOutlineView(frame: .zero)
        outlineView.usesAlternatingRowBackgroundColors = true
        outlineView.allowsMultipleSelection = false
        outlineView.columnAutoresizingStyle = .sequentialColumnAutoresizingStyle
        outlineView.rowHeight = 24
        outlineView.target = context.coordinator
        outlineView.doubleAction = #selector(Coordinator.handleDoubleClick(_:))
        outlineView.dataSource = context.coordinator
        outlineView.delegate = context.coordinator

        let selectColumn = NSTableColumn(identifier: .selectColumn)
        selectColumn.title = "Sel"
        selectColumn.width = 46
        selectColumn.minWidth = 40
        selectColumn.maxWidth = 55
        outlineView.addTableColumn(selectColumn)

        let nameColumn = NSTableColumn(identifier: .nameColumn)
        nameColumn.title = "Name"
        nameColumn.width = 270
        nameColumn.minWidth = 180
        outlineView.addTableColumn(nameColumn)
        outlineView.outlineTableColumn = nameColumn

        let pathColumn = NSTableColumn(identifier: .pathColumn)
        pathColumn.title = "Path"
        pathColumn.width = 430
        pathColumn.minWidth = 240
        outlineView.addTableColumn(pathColumn)

        let sizeColumn = NSTableColumn(identifier: .sizeColumn)
        sizeColumn.title = "Size"
        sizeColumn.width = 115
        sizeColumn.minWidth = 95
        outlineView.addTableColumn(sizeColumn)

        let dateColumn = NSTableColumn(identifier: .dateColumn)
        dateColumn.title = "Modified"
        dateColumn.width = 155
        dateColumn.minWidth = 120
        outlineView.addTableColumn(dateColumn)

        let recentColumn = NSTableColumn(identifier: .recentColumn)
        recentColumn.title = "Recent"
        recentColumn.width = 75
        recentColumn.minWidth = 65
        recentColumn.resizingMask = .autoresizingMask
        outlineView.addTableColumn(recentColumn)

        let scrollView = NSScrollView(frame: .zero)
        scrollView.borderType = .bezelBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = outlineView

        let menu = NSMenu()
        menu.delegate = context.coordinator
        outlineView.menu = menu

        context.coordinator.attach(outlineView: outlineView)
        context.coordinator.apply(parent: self)
        context.coordinator.update(groups: groups, selectedIDs: selectedIDs)

        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.apply(parent: self)
        context.coordinator.update(groups: groups, selectedIDs: selectedIDs)
    }
}

extension DuplicateOutlineView {
    final class OutlineNode: NSObject {
        enum Kind {
            case group(DuplicateGroup)
            case file(DuplicateFile, groupHash: String)
        }

        let kind: Kind
        var children: [OutlineNode]

        init(kind: Kind, children: [OutlineNode] = []) {
            self.kind = kind
            self.children = children
        }
    }

    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
        private var groups: [DuplicateGroup] = []
        private var selectedIDs: Set<UUID> = []
        private var isRecent: (Date?) -> Bool
        private var onToggle: (DuplicateFile) -> Void
        private var onReveal: (URL) -> Void
        private var onQuickLook: (URL) -> Void

        private weak var outlineView: NSOutlineView?
        private var rootNodes: [OutlineNode] = []
        private var groupSignatures: [GroupSignature] = []
        private let byteFormatter: ByteCountFormatter = {
            let formatter = ByteCountFormatter()
            formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
            formatter.countStyle = .file
            return formatter
        }()
        private let dateFormatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter
        }()

        init(parent: DuplicateOutlineView) {
            isRecent = parent.isRecent
            onToggle = parent.onToggle
            onReveal = parent.onReveal
            onQuickLook = parent.onQuickLook
        }

        func attach(outlineView: NSOutlineView) {
            self.outlineView = outlineView
        }

        func apply(parent: DuplicateOutlineView) {
            isRecent = parent.isRecent
            onToggle = parent.onToggle
            onReveal = parent.onReveal
            onQuickLook = parent.onQuickLook
        }

        func update(groups: [DuplicateGroup], selectedIDs: Set<UUID>) {
            let newSignatures = groups.map { GroupSignature(hash: $0.hash, fileIDs: $0.files.map(\.id)) }
            let needsRebuild = newSignatures != groupSignatures

            self.groups = groups
            self.selectedIDs = selectedIDs

            if needsRebuild {
                groupSignatures = newSignatures
                rebuildNodes()
                outlineView?.reloadData()
                applyDefaultExpansion()
            } else {
                refreshVisibleSelectionControls()
            }
        }

        private func rebuildNodes() {
            rootNodes = groups.map { group in
                let children = group.files.map { file in
                    OutlineNode(kind: .file(file, groupHash: group.hash))
                }
                return OutlineNode(kind: .group(group), children: children)
            }
        }

        private func applyDefaultExpansion() {
            guard let outlineView else { return }
            for node in rootNodes {
                outlineView.collapseItem(node)
            }
            guard rootNodes.count <= 40 else { return }
            for node in rootNodes.prefix(20) {
                outlineView.expandItem(node)
            }
        }

        private func refreshVisibleSelectionControls() {
            guard let outlineView else { return }
            let selectColumnIndex = outlineView.column(withIdentifier: .selectColumn)
            guard selectColumnIndex != -1 else { return }

            for row in 0..<outlineView.numberOfRows {
                guard
                    let checkbox = outlineView.view(
                        atColumn: selectColumnIndex,
                        row: row,
                        makeIfNecessary: false
                    ) as? NSButton
                else {
                    continue
                }

                if
                    let node = outlineView.item(atRow: row) as? OutlineNode,
                    case let .file(file, _) = node.kind
                {
                    checkbox.state = selectedIDs.contains(file.id) ? .on : .off
                }
            }
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let node = item as? OutlineNode else {
                return rootNodes.count
            }
            return node.children.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            guard let node = item as? OutlineNode else {
                return rootNodes[index]
            }
            return node.children[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let node = item as? OutlineNode else { return false }
            return !node.children.isEmpty
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard
                let tableColumn,
                let node = item as? OutlineNode
            else {
                return nil
            }

            switch tableColumn.identifier {
            case .selectColumn:
                return makeSelectCell(node: node)
            case .nameColumn:
                return makeLabelCell(text: nameText(for: node), bold: isFileNode(node))
            case .pathColumn:
                return makeLabelCell(text: pathText(for: node), truncation: .byTruncatingMiddle)
            case .sizeColumn:
                return makeLabelCell(text: sizeText(for: node), alignment: .right)
            case .dateColumn:
                return makeLabelCell(text: dateText(for: node))
            case .recentColumn:
                return makeLabelCell(text: recentText(for: node))
            default:
                return nil
            }
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard
                let outlineView,
                let file = fileForContextMenu(in: outlineView)
            else {
                return
            }

            let quickLook = NSMenuItem(
                title: "Quick Look",
                action: #selector(handleQuickLookMenuAction(_:)),
                keyEquivalent: ""
            )
            quickLook.target = self
            quickLook.representedObject = file.url
            menu.addItem(quickLook)

            let reveal = NSMenuItem(
                title: "Show in Finder",
                action: #selector(handleRevealMenuAction(_:)),
                keyEquivalent: ""
            )
            reveal.target = self
            reveal.representedObject = file.url
            menu.addItem(reveal)
        }

        @objc
        private func handleToggleSelection(_ sender: NSButton) {
            guard let outlineView else { return }
            let row = outlineView.row(for: sender)
            guard
                row >= 0,
                let node = outlineView.item(atRow: row) as? OutlineNode,
                case let .file(file, _) = node.kind
            else {
                return
            }
            onToggle(file)
        }

        @objc
        func handleDoubleClick(_ sender: Any?) {
            guard
                let outlineView,
                let file = fileForDoubleClick(in: outlineView)
            else {
                return
            }
            onQuickLook(file.url)
        }

        @objc
        private func handleQuickLookMenuAction(_ sender: NSMenuItem) {
            guard let url = sender.representedObject as? URL else { return }
            onQuickLook(url)
        }

        @objc
        private func handleRevealMenuAction(_ sender: NSMenuItem) {
            guard let url = sender.representedObject as? URL else { return }
            onReveal(url)
        }

        private func fileForContextMenu(in outlineView: NSOutlineView) -> DuplicateFile? {
            let row = outlineView.clickedRow
            guard row >= 0 else { return nil }
            return file(for: outlineView.item(atRow: row))
        }

        private func fileForDoubleClick(in outlineView: NSOutlineView) -> DuplicateFile? {
            let row = outlineView.clickedRow >= 0 ? outlineView.clickedRow : outlineView.selectedRow
            guard row >= 0 else { return nil }
            return file(for: outlineView.item(atRow: row))
        }

        private func file(for item: Any?) -> DuplicateFile? {
            guard
                let node = item as? OutlineNode,
                case let .file(file, _) = node.kind
            else {
                return nil
            }
            return file
        }

        private func isFileNode(_ node: OutlineNode) -> Bool {
            if case .file = node.kind {
                return true
            }
            return false
        }

        private func nameText(for node: OutlineNode) -> String {
            switch node.kind {
            case let .group(group):
                return "\(group.files.count) files • reclaim \(formatBytes(group.reclaimableBytes))"
            case let .file(file, _):
                return file.url.lastPathComponent
            }
        }

        private func pathText(for node: OutlineNode) -> String {
            switch node.kind {
            case .group:
                return ""
            case let .file(file, _):
                return file.url.path
            }
        }

        private func sizeText(for node: OutlineNode) -> String {
            switch node.kind {
            case let .group(group):
                return formatBytes(group.fileSize)
            case let .file(file, _):
                return formatBytes(file.size)
            }
        }

        private func dateText(for node: OutlineNode) -> String {
            guard case let .file(file, _) = node.kind, let modifiedAt = file.modifiedAt else {
                return ""
            }
            return dateFormatter.string(from: modifiedAt)
        }

        private func recentText(for node: OutlineNode) -> String {
            guard case let .file(file, _) = node.kind else {
                return ""
            }
            return isRecent(file.modifiedAt) ? "Recent" : ""
        }

        private func formatBytes(_ bytes: Int) -> String {
            byteFormatter.string(fromByteCount: Int64(bytes))
        }

        private func makeSelectCell(node: OutlineNode) -> NSView {
            switch node.kind {
            case .group:
                let view = makeLabelCell(text: "—", alignment: .center)
                return view
            case let .file(file, _):
                let button = NSButton(checkboxWithTitle: "", target: self, action: #selector(handleToggleSelection(_:)))
                button.setButtonType(.switch)
                button.state = selectedIDs.contains(file.id) ? .on : .off
                button.alignment = .center
                button.identifier = NSUserInterfaceItemIdentifier("selectCheckbox")
                button.controlSize = .small
                return button
            }
        }

        private func makeLabelCell(
            text: String,
            bold: Bool = false,
            alignment: NSTextAlignment = .left,
            truncation: NSLineBreakMode = .byTruncatingTail
        ) -> NSView {
            let label = NSTextField(labelWithString: text)
            label.alignment = alignment
            label.lineBreakMode = truncation
            label.usesSingleLineMode = true
            label.font = bold ? .boldSystemFont(ofSize: NSFont.systemFontSize) : .systemFont(ofSize: NSFont.systemFontSize)
            return label
        }
    }

    private struct GroupSignature: Equatable {
        let hash: String
        let fileIDs: [UUID]
    }
}

private extension NSUserInterfaceItemIdentifier {
    static let selectColumn = NSUserInterfaceItemIdentifier("select")
    static let nameColumn = NSUserInterfaceItemIdentifier("name")
    static let pathColumn = NSUserInterfaceItemIdentifier("path")
    static let sizeColumn = NSUserInterfaceItemIdentifier("size")
    static let dateColumn = NSUserInterfaceItemIdentifier("date")
    static let recentColumn = NSUserInterfaceItemIdentifier("recent")
}
