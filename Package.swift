// swift-tools-version:6.4
import PackageDescription

let package = Package(
    name: "UniqueString",
    platforms: [
        .iOS(.v27),
        .tvOS(.v27),
        .macOS(.v27),
        .watchOS(.v27),
        .visionOS(.v27),
    ],
    products: [
        .library(
            name: "UniqueString",
            targets: ["UniqueString"]),
    ],
    targets: [
        .target(
            name: "UniqueString",
            swiftSettings: [
                .enableExperimentalFeature("Lifetimes"),
                .treatWarning("EmbeddedRestrictions", as: .error)
            ]),
        .testTarget(
            name: "UniqueStringTests",
            dependencies: [
                .target(name: "UniqueString"),
            ],
            swiftSettings: [
                .enableExperimentalFeature("Lifetimes"),
                .treatWarning("EmbeddedRestrictions", as: .error)
            ]),
    ]
)
