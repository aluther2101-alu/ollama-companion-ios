// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OllamaCompanion",
    defaultLocalization: "de",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OllamaCompanionCore",
            targets: ["OllamaCompanionCore"]
        )
    ],
    targets: [
        .systemLibrary(
            name: "CSQLite3",
            pkgConfig: "sqlite3",
            providers: [
                .apt(["libsqlite3-dev"])
            ]
        ),
        .target(
            name: "OllamaCompanionCore",
            dependencies: [
                .target(name: "CSQLite3", condition: .when(platforms: [.linux]))
            ],
            path: "Sources/OllamaCompanionCore"
        ),
        .testTarget(
            name: "OllamaCompanionCoreTests",
            dependencies: ["OllamaCompanionCore"],
            path: "Tests/OllamaCompanionCoreTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
