// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BlogPaste",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "BlogPasteKit", swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]),
        .executableTarget(name: "BlogPaste", dependencies: ["BlogPasteKit"]),
        .testTarget(name: "BlogPasteKitTests", dependencies: ["BlogPasteKit"], swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]),
    ]
)
