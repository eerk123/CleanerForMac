import AppKit
import Foundation
#if canImport(QuickLookUI)
import QuickLookUI
#endif
#if canImport(QuickLook)
import QuickLook
#endif

final class FilePreviewService: FilePreviewing {
    private let workspace: NSWorkspace
    private var previewDataSource: PreviewPanelDataSource?

    init(workspace: NSWorkspace = .shared) {
        self.workspace = workspace
    }

    func revealInFinder(url: URL) {
        workspace.activateFileViewerSelecting([url.standardizedFileURL])
    }

    func quickLook(url: URL) {
        let standardizedURL = url.standardizedFileURL

#if canImport(QuickLookUI) && canImport(QuickLook)
        guard let panel = QLPreviewPanel.shared() else {
            workspace.open(standardizedURL)
            return
        }

        let dataSource = PreviewPanelDataSource(url: standardizedURL)
        previewDataSource = dataSource
        panel.dataSource = dataSource
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)

        if !panel.isVisible {
            workspace.open(standardizedURL)
        }
#else
        workspace.open(standardizedURL)
#endif
    }
}

#if canImport(QuickLookUI) && canImport(QuickLook)
private final class PreviewPanelDataSource: NSObject, QLPreviewPanelDataSource {
    private let previewURL: URL

    init(url: URL) {
        previewURL = url
    }

    func numberOfPreviewItems(in _: QLPreviewPanel!) -> Int {
        1
    }

    func previewPanel(_: QLPreviewPanel!, previewItemAt _: Int) -> QLPreviewItem! {
        previewURL as NSURL
    }
}
#endif
