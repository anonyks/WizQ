// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WizQ",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "WizQ",
            path: "Sources/WizQ",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
