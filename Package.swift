// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Shrinkroll",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ShrinkrollCore", targets: ["ShrinkrollCore"]),
    ],
    targets: [
        .target(
            name: "ShrinkrollCore",
            path: "Sources/ShrinkrollCore"
        ),
        .target(
            name: "ShrinkrollMediaServices",
            dependencies: ["ShrinkrollCore"],
            path: "Sources/ShrinkrollApp/Services",
            exclude: ["PhotoLibraryActor.swift"]
        ),
        .testTarget(
            name: "ShrinkrollCoreTests",
            dependencies: ["ShrinkrollCore"],
            path: "Tests/ShrinkrollCoreTests"
        ),
        .testTarget(
            name: "ShrinkrollMediaTests",
            dependencies: ["ShrinkrollCore", "ShrinkrollMediaServices"],
            path: "Tests/ShrinkrollMediaTests"
        ),
    ]
)
