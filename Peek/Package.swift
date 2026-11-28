// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Peek",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Peek",
            path: "Sources/Peek",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "PeekTests",
            dependencies: ["Peek"],
            path: "Tests/PeekTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
