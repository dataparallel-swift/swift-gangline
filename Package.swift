// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "swift-gangline",
    platforms: [.macOS("26.0")], // InlineArray, value generics
    products: [
        .library(name: "Gangline",           targets: ["Gangline"]),
        .library(name: "GanglineCore",       targets: ["GanglineCore"]),
        .library(name: "GanglineSequential", targets: ["GanglineSequential"]),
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
            name: "GanglineSequential",
            dependencies: [
                "GanglineCore",
            ]
        ),
        .testTarget(
            name: "GanglineTests",
            dependencies: [
                "Gangline",
                "GanglineSequential",
            ]
        ),
        .testTarget(
            name: "GanglineCoreTests",
            dependencies: [
                "GanglineCore",
            ]
        ),
        .testTarget(
            name: "GanglineSequentialTests",
            dependencies: [
                "GanglineCore",
                "GanglineSequential",
            ]
        ),
        .testTarget(
            name: "GanglineDocumentationTests",
            dependencies: [
                "Gangline",
                "GanglineSequential",
            ],
            path: "Snippets"
        ),
    ],
    swiftLanguageModes: [.v6]
)
