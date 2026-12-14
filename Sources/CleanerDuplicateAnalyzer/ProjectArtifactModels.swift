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

    /// Generic names like `build` or `dist` are also used for real work folders, so a match only
    /// counts when the surrounding files prove it is a generated artifact. A marker starting with
    /// `*` matches by suffix (e.g. `*.xcodeproj`).
    var evidence: ProjectArtifactEvidence {
        switch self {
        case .nodeModules:
            return .parentContainsAny(["package.json"])
        case .buildDir:
            return .parentContainsAny([
                "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts",
                "pubspec.yaml", "package.json", "CMakeLists.txt", "setup.py", "pyproject.toml",
                "*.xcodeproj", "*.xcworkspace"
            ])
        case .targetDir:
            return .parentContainsAny(["Cargo.toml", "pom.xml", "build.sbt"])
        case .swiftBuild:
            return .parentContainsAny(["Package.swift"])
        case .dist:
            return .parentContainsAny(["package.json", "setup.py", "pyproject.toml"])
        case .dartTool:
            return .parentContainsAny(["pubspec.yaml"])
        case .pods:
            return .parentContainsAny(["Podfile", "Podfile.lock"])
        case .venv, .dotVenv:
            return .selfContainsAny(["pyvenv.cfg"])
        case .pycache:
            return .nameOnly
        }
    }
}

enum ProjectArtifactEvidence {
    case parentContainsAny([String])
    case selfContainsAny([String])
    case nameOnly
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
        let existing = relativePaths.compactMap { relativePath -> URL? in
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
        // `Development/workspace` lives inside `Development`. Scanning both finds the same
        // artifact twice and crashes the result lookup.
        return existing.filter { candidate in
            let candidatePath = candidate.standardizedFileURL.path
            return !existing.contains { other in
                let otherPath = other.standardizedFileURL.path
                return otherPath != candidatePath && PathPrefix.isSameOrDescendant(candidate, of: other)
            }
        }
    }
}
