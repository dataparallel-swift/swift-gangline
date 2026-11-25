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
        // Only this raw control fixture exposes internal declarations to its clients.
        .target(
            name: "GanglineLockControls",
            dependencies: [.product(name: "Gangline", package: "swift-gangline")],
            swiftSettings: [.unsafeFlags(["-enable-testing"])]
        ),
        .executableTarget(
            name: "GanglineSlotLockProbe",
            dependencies: [
                "GanglineLockControls",
                .product(name: "Gangline", package: "swift-gangline"),
                .product(name: "GanglineMulticore", package: "swift-gangline"),
                .product(name: "GanglineSequential", package: "swift-gangline"),
            ],
            path: "SlotLocks"
        ),
        .testTarget(
            name: "GanglineLockControlTests",
            dependencies: [
                .product(name: "Gangline", package: "swift-gangline"),
                .product(name: "GanglineMulticore", package: "swift-gangline"),
                .product(name: "GanglineSequential", package: "swift-gangline"),
            ]
        ),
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
