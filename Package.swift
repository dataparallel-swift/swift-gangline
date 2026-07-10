// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "swift-gangline",
    platforms: [.macOS("26.0")], // InlineArray, value generics
    products: [
        .library(name: "GanglineCore", targets: ["GanglineCore"]),
    ],
    targets: [
        .target(
            name: "GanglineCore"
        ),
        .testTarget(
            name: "GanglineCoreTests",
            dependencies: [
                "GanglineCore",
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
