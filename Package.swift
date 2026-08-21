// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CleanerDuplicateAnalyzer",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "CleanerDuplicateAnalyzer",
            targets: ["CleanerDuplicateAnalyzer"]
        )
    ],
    targets: [
        .executableTarget(
            name: "CleanerDuplicateAnalyzer",
            path: "Sources/CleanerDuplicateAnalyzer",
            linkerSettings: [
                .linkedFramework("QuickLook"),
                .linkedFramework("QuickLookUI")
            ]
        ),
        .testTarget(
            name: "CleanerDuplicateAnalyzerTests",
            dependencies: ["CleanerDuplicateAnalyzer"],
            path: "Tests/CleanerDuplicateAnalyzerTests"
        )
    ]
)
