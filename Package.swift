// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NHCKit",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
    ],
    products: [
        .library(name: "NHCKit", targets: ["NHCKit"]),
    ],
    targets: [
        .target(
            name: "NHCKit",
            path: "NHCKit/Sources/NHCKit"
        ),
        .testTarget(
            name: "NHCKitTests",
            dependencies: ["NHCKit"],
            path: "NHCKit/Tests/NHCKitTests"
        ),
    ]
)
