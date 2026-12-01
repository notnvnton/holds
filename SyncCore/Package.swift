// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SyncCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "SyncCore", targets: ["SyncCore"]),
        .library(name: "CalendarBridge", targets: ["CalendarBridge"]),
        // Shared SwiftUI pieces: day grid geometry, colors, event views. No AppKit,
        // so the same code can serve the Mac window and later iPhone and iPad.
        .library(name: "HoldsUI", targets: ["HoldsUI"]),
        // Build 10A.1: Google sign-in from the device, no server, no library.
        // Apart from SyncCore, which stays plain logic with no network.
        .library(name: "GoogleCalendar", targets: ["GoogleCalendar"]),
        .executable(name: "holds-cli", targets: ["holds-cli"]),
    ],
    targets: [
        .target(name: "SyncCore"),
        .target(name: "CalendarBridge", dependencies: ["SyncCore"]),
        .target(name: "HoldsUI", dependencies: ["SyncCore"]),
        // 10A.3a: reads the work calendar into SyncCore's values. Still the
        // only module with network; SyncCore stays plain logic.
        .target(name: "GoogleCalendar", dependencies: ["SyncCore"]),
        .executableTarget(
            name: "holds-cli",
            dependencies: ["SyncCore", "CalendarBridge"],
            linkerSettings: [
                // Embeds Info.plist into the binary so macOS can show the
                // calendar permission prompt for a command-line tool.
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Support/Info.plist",
                ]),
            ]
        ),
        .testTarget(name: "SyncCoreTests", dependencies: ["SyncCore"]),
        .testTarget(name: "HoldsUITests", dependencies: ["HoldsUI", "SyncCore"]),
        .testTarget(name: "GoogleCalendarTests", dependencies: ["GoogleCalendar", "SyncCore"]),
    ]
)
