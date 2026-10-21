// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "GanglineExternalConsumers",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(name: "swift-gangline", path: "../.."),
    ],
    targets: [
        .executableTarget(
            name: "GanglineConsumer",
            dependencies: [
                .product(name: "Gangline", package: "swift-gangline"),
                .product(name: "GanglineSequential", package: "swift-gangline"),
            ]
        ),
        .executableTarget(
            name: "GanglineCoreConsumer",
            dependencies: [
                .product(name: "GanglineCore", package: "swift-gangline"),
            ]
        ),
        .executableTarget(
            name: "GanglineMulticoreConsumer",
            dependencies: [
                .product(name: "Gangline", package: "swift-gangline"),
                .product(name: "GanglineMulticore", package: "swift-gangline"),
            ]
        ),
        .executableTarget(
            name: "GanglineSequentialConsumer",
            dependencies: [
                .product(name: "GanglineSequential", package: "swift-gangline"),
            ]
        ),
        .testTarget(
            name: "GanglineTestKitConsumer",
            dependencies: [
                .product(name: "GanglineCore", package: "swift-gangline"),
                .product(name: "GanglineTestKit", package: "swift-gangline"),
            ],
            path: "Tests/GanglineTestKitConsumer"
        ),
    ],
    swiftLanguageModes: [.v6]
)
