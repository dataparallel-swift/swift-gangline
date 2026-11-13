// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "swift-gangline",
    platforms: [.macOS("26.0")], // InlineArray, value generics
    products: [
        .library(name: "Gangline",           targets: ["Gangline"]),
        .library(name: "GanglineCore",       targets: ["GanglineCore"]),
        .library(name: "GanglineMulticore",  targets: ["GanglineMulticore"]),
        .library(name: "GanglineSequential", targets: ["GanglineSequential"]),
        .library(name: "GanglineTestKit",    targets: ["GanglineTestKit"]),
    ],
    targets: [
        .target(
            name: "Gangline",
            dependencies: [
                "GanglineCore",
            ]
        ),
        .target(
            name: "GanglineCore"
        ),
        .target(
            name: "GanglineMulticore",
            dependencies: [
                "GanglineCore",
            ]
        ),
        .target(
            name: "GanglineSequential",
            dependencies: [
                "GanglineCore",
            ]
        ),
        .target(
            name: "GanglineTestKit",
            dependencies: [
                "GanglineCore",
            ]
        ),
        .testTarget(
            name: "GanglineTests",
            dependencies: [
                "Gangline",
                "GanglineMulticore",
                "GanglineSequential",
                "GanglineTestKit",
            ]
        ),
        .testTarget(
            name: "GanglineCoreTests",
            dependencies: [
                "GanglineCore",
                "GanglineTestKit",
            ]
        ),
        .testTarget(
            name: "GanglineMulticoreTests",
            dependencies: [
                "Gangline",
                "GanglineMulticore",
                "GanglineSequential",
                "GanglineTestKit",
            ]
        ),
        .testTarget(
            name: "GanglineTestKitTests",
            dependencies: [
                "GanglineCore",
                "GanglineTestKit",
            ]
        ),
        .testTarget(
            name: "GanglineSequentialTests",
            dependencies: [
                "GanglineCore",
                "GanglineSequential",
                "GanglineTestKit",
            ]
        ),
        .testTarget(
            name: "GanglineDocumentationTests",
            dependencies: [
                "Gangline",
                "GanglineMulticore",
                "GanglineSequential",
                "GanglineTestKit",
            ],
            path: "Snippets"
        ),
    ],
    swiftLanguageModes: [.v6]
)
