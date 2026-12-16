// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OtoniKit",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "OtoniCore", targets: ["OtoniCore"])],
    targets: [
        .target(name: "OtoniCore"),
        .testTarget(name: "OtoniCoreTests", dependencies: ["OtoniCore"]),
    ],
    swiftLanguageModes: [.v5]
)
