// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TetherKit",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        // Pure Swift: wire protocol, pairing crypto, signaling envelopes. No WebRTC.
        .library(name: "TetherCore", targets: ["TetherCore"]),
        // WebRTC helpers shared by the Mac host and the iOS client.
        .library(name: "TetherRTC", targets: ["TetherRTC"]),
        // Headless test client: pair, ping, Skydive commands and voice over the LAN or the tunnel.
        .executable(name: "tether-cli", targets: ["tether-cli"]),
    ],
    dependencies: [
        .package(url: "https://github.com/stasel/WebRTC.git", exact: "159.0.0"),
    ],
    targets: [
        .target(
            name: "TetherCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "TetherRTC",
            dependencies: ["TetherCore", .product(name: "WebRTC", package: "WebRTC")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "tether-cli",
            dependencies: ["TetherCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "TetherCoreTests",
            dependencies: ["TetherCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
