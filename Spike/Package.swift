// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PeekSpike",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "PeekSpike", path: "Sources/PeekSpike", swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
