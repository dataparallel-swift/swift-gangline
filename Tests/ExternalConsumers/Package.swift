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
            ]
        ),
        .executableTarget(
            name: "GanglineCoreConsumer",
            dependencies: [
                .product(name: "GanglineCore", package: "swift-gangline"),
            ]
        ),
        .executableTarget(
            name: "GanglineSequentialConsumer",
            dependencies: [
                .product(name: "GanglineSequential", package: "swift-gangline"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
