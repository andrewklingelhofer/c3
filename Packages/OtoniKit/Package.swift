// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OtoniKit",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        // Pure Swift: wire protocol, pairing crypto, signaling envelopes. No WebRTC.
        .library(name: "OtoniCore", targets: ["OtoniCore"]),
        // WebRTC helpers shared by the Mac host and the iOS client.
        .library(name: "OtoniRTC", targets: ["OtoniRTC"]),
        // Headless test client: pair, ping, Skydive commands and voice over the LAN or the tunnel.
        .executable(name: "otoni-cli", targets: ["otoni-cli"]),
    ],
    dependencies: [
        .package(url: "https://github.com/stasel/WebRTC.git", exact: "159.0.0"),
    ],
    targets: [
        .target(
            name: "OtoniCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "OtoniRTC",
            dependencies: ["OtoniCore", .product(name: "WebRTC", package: "WebRTC")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "otoni-cli",
            dependencies: ["OtoniCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "OtoniCoreTests",
            dependencies: ["OtoniCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
