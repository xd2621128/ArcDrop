// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ArcDrop",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ArcDrop", targets: ["ArcDrop"])
    ],
    targets: [
        .target(
            name: "ArcDropCore",
            path: "Sources/ArcDropCore"
        ),
        .executableTarget(
            name: "ArcDrop",
            dependencies: ["ArcDropCore"],
            path: "Sources/ArcDrop"
        ),
        .testTarget(
            name: "ArcDropCoreTests",
            dependencies: ["ArcDropCore"],
            path: "Tests/ArcDropCoreTests"
        )
    ]
)
