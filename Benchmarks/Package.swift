// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "GanglineBenchmarks",
    platforms: [
        .macOS(.v26),
    ],
    dependencies: [
        .package(name: "swift-gangline", path: ".."),
    ],
    targets: [
        .target(
            name: "GanglineBenchmarkFixtures",
            dependencies: [
                .product(name: "Gangline", package: "swift-gangline"),
            ]
        ),
        .executableTarget(
            name: "GanglineBenchmarks",
            dependencies: [
                "GanglineBenchmarkFixtures",
                .product(name: "Gangline", package: "swift-gangline"),
                .product(name: "GanglineMulticore", package: "swift-gangline"),
                .product(name: "GanglineSequential", package: "swift-gangline"),
            ]
        ),
    ]
)
