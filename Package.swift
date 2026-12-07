// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TrackballRemapper",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "TrackballRemapper", targets: ["TrackballRemapper"]),
        .executable(name: "perch", targets: ["perch"]),
    ],
    dependencies: [
        // On-device speech for the teleprompter's Voice mode (MIT). Pinned: 1.1.1 is the newest release (2026-10-08) and builds with
        // the Swift 6 toolchain in Swift 5 mode. Its WhisperKit library links only its own ArgmaxCore; swift-argument-parser is
        // resolved for its command-line tool but not built into Perch. Only the app target uses it; RemapperCore and `perch` do not.
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "1.1.1"),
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
            dependencies: ["RemapperCore", .product(name: "WhisperKit", package: "WhisperKit")],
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
