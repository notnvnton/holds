// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SyncCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "SyncCore", targets: ["SyncCore"]),
        .library(name: "CalendarBridge", targets: ["CalendarBridge"]),
        .executable(name: "holds-cli", targets: ["holds-cli"]),
    ],
    targets: [
        .target(name: "SyncCore"),
        .target(name: "CalendarBridge", dependencies: ["SyncCore"]),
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
    ]
)
