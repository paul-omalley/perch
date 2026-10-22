// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TrackballRemapper",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "TrackballRemapper", targets: ["TrackballRemapper"]),
        .executable(name: "perch", targets: ["perch"]),
    ],
    targets: [
        // Pure logic: activation gate, HID report parsing, config, geometry.
        // No AppKit/IOKit so it is fast to test.
        .target(
            name: "RemapperCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The menu-bar app: HID input, event tap, overlays, actions.
        .executableTarget(
            name: "TrackballRemapper",
            dependencies: ["RemapperCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The `perch` command-line tool: talks to the running app (docs/perch-automation.md).
        .executableTarget(
            name: "perch",
            dependencies: ["RemapperCore"],
            path: "Sources/PerchCLI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "RemapperCoreTests",
            dependencies: ["RemapperCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
