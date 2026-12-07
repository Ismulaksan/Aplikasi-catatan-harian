// swift-tools-version: 6.0
// DayNoteCore: platform-independent domain logic for DAYNOTE AI.
// Contains no UI, no persistence, and no network code so that it can be unit-tested
// on any Swift toolchain (including CI machines without Xcode) and reused by the
// app, the widget extension, and the App Intents extension.
import PackageDescription

let package = Package(
    name: "DayNoteCore",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(name: "DayNoteCore", targets: ["DayNoteCore"]),
        .executable(name: "DayNoteBridge", targets: ["DayNoteBridge"]),
    ],
    targets: [
        .target(
            name: "DayNoteCore",
            path: "Sources/DayNoteCore"
        ),
        .executableTarget(
            name: "DayNoteBridge",
            dependencies: ["DayNoteCore"],
            path: "Sources/DayNoteBridge"
        ),
        .testTarget(
            name: "DayNoteCoreTests",
            dependencies: ["DayNoteCore"],
            path: "Tests/DayNoteCoreTests"
        ),
    ]
)
