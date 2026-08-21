import Foundation

enum ProjectArtifactKind: String, CaseIterable {
    case nodeModules = "node_modules"
    case buildDir = "build"
    case targetDir = "target"
    case swiftBuild = ".build"
    case dist = "dist"
    case dartTool = ".dart_tool"
    case pods = "Pods"
    case venv = "venv"
    case dotVenv = ".venv"
    case pycache = "__pycache__"

    var matchDirectoryName: String { rawValue }
}

struct ProjectArtifactItem: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let projectName: String
    let kind: ProjectArtifactKind
    let sizeBytes: Int
    let fileCount: Int
    let lastModified: Date?
    let isRecent: Bool
}

enum ProjectArtifactScanDefaults {
    static let recentThresholdDays = 7

    static func defaultRoots(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        let relativePaths = [
            "Projects",
            "GitHub",
            "dev",
            "Development",
            "Development/workspace",
            "Desktop"
        ]

        let fileManager = FileManager.default
        return relativePaths.compactMap { relativePath in
            let candidate = homeDirectory
                .appendingPathComponent(relativePath, isDirectory: true)
                .standardizedFileURL
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else {
                return nil
            }
            return candidate
        }
    }
}
