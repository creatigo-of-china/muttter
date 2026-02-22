// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Muttter",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Muttter",
            path: "Sources/Muttter",
            resources: [],
            swiftSettings: [
                .unsafeFlags(["-framework", "Carbon"], .when(platforms: [.macOS]))
            ]
        )
    ]
)
