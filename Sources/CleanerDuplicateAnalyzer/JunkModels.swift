import Foundation

enum JunkCategory: String, CaseIterable {
    case userCaches = "User Caches"
    case systemLogs = "System Logs"
    case xcodeDerivedData = "Xcode DerivedData"
    case xcodeDeviceSupport = "Xcode Device Support"
    case simulatorCaches = "Simulator Caches"
    case gradleCache = "Gradle Cache"
    case pubCache = "Pub Cache"
    case cocoaPodsCache = "CocoaPods Cache"
    case npmCache = "npm Cache"
    case trash = "Trash"
}

struct JunkItem: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let sizeBytes: Int
    let fileCount: Int
    let category: JunkCategory
    let displayName: String
    let detail: String
}

struct JunkRule: Hashable, Sendable {
    let category: JunkCategory
    let displayName: String
    let homeRelativePath: String
    let detail: String

    func resolvedURL(homeDirectory: URL) -> URL {
        homeDirectory
            .appendingPathComponent(homeRelativePath, isDirectory: true)
            .standardizedFileURL
    }
}

enum JunkRules {
    static let curated: [JunkRule] = [
        JunkRule(
            category: .userCaches,
            displayName: "User Caches",
            homeRelativePath: "Library/Caches",
            detail: "App cache - regenerated automatically"
        ),
        JunkRule(
            category: .systemLogs,
            displayName: "System Logs",
            homeRelativePath: "Library/Logs",
            detail: "Log files - safe to delete"
        ),
        JunkRule(
            category: .xcodeDerivedData,
            displayName: "Xcode DerivedData",
            homeRelativePath: "Library/Developer/Xcode/DerivedData",
            detail: "Xcode build cache - rebuilt on next build"
        ),
        JunkRule(
            category: .xcodeDeviceSupport,
            displayName: "Xcode Device Support",
            homeRelativePath: "Library/Developer/Xcode/iOS DeviceSupport",
            detail: "Old device debug symbols - large, regenerated"
        ),
        JunkRule(
            category: .simulatorCaches,
            displayName: "Simulator Caches",
            homeRelativePath: "Library/Developer/CoreSimulator/Caches",
            detail: "Simulator caches"
        ),
        JunkRule(
            category: .gradleCache,
            displayName: "Gradle Cache",
            homeRelativePath: ".gradle/caches",
            detail: "Gradle dependency cache - re-downloaded"
        ),
        JunkRule(
            category: .pubCache,
            displayName: "Pub Cache",
            homeRelativePath: ".pub-cache",
            detail: "Flutter/Dart package cache - re-downloaded"
        ),
        JunkRule(
            category: .cocoaPodsCache,
            displayName: "CocoaPods Cache",
            homeRelativePath: "Library/Caches/CocoaPods",
            detail: "CocoaPods cache"
        ),
        JunkRule(
            category: .npmCache,
            displayName: "npm Cache",
            homeRelativePath: ".npm",
            detail: "npm cache - re-downloaded"
        ),
        JunkRule(
            category: .trash,
            displayName: "Trash",
            homeRelativePath: ".Trash",
            detail: "Items already in Trash"
        )
    ]

    static func allowlistRoots(homeDirectory: URL) -> [URL] {
        curated.map { $0.resolvedURL(homeDirectory: homeDirectory) }
    }
}
