// swift-tools-version:5.10
// lidguard for the menu bar. `swift test` runs the unit tests; ../build.sh assembles lidguard.app.
import PackageDescription

let package = Package(
    name: "lidguard",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "lidguard", targets: ["LidguardApp"]),
        .library(name: "LidguardKit", targets: ["LidguardKit"]),
    ],
    targets: [
        // Everything that can be tested without a window: the contract types, the fold, the copy, the glyphs' geometry,
        // the CLI runner and the formatting.
        .target(name: "LidguardKit", path: "Sources/LidguardKit"),
        // The SwiftUI app: the menu-bar extra, Settings, first run, History, notifications and the Dock tile.
        .executableTarget(name: "LidguardApp", dependencies: ["LidguardKit"], path: "Sources/LidguardApp"),
        // Draws the app icon's sizes and the glyphs' SVG sources at build time (build.sh).
        .executableTarget(name: "lidguard-assets", dependencies: ["LidguardKit"], path: "Tools/lidguard-assets"),
        .testTarget(
            name: "LidguardKitTests",
            dependencies: ["LidguardKit"],
            path: "Tests/LidguardKitTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
