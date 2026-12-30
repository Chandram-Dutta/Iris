// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Iris",
    products: [
        .library(
            name: "Iris",
            targets: ["Iris"]
        ),
        .executable(
            name: "IrisRunner",
            targets: ["IrisRunner"]
        ),
        .executable(
            name: "Breakout",
            targets: ["Breakout"]
        ),
        .executable(
            name: "Snake",
            targets: ["Snake"]
        ),
        .executable(
            name: "SpaceShooter",
            targets: ["SpaceShooter"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-docc-plugin", from: "1.3.0"),
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", from: "0.57.0"),
    ],
    targets: [
        .target(
            name: "Iris",
            dependencies: [
                .product(
                    name: "JavaScriptKit", package: "JavaScriptKit",
                    condition: .when(platforms: [.wasi])),
                .product(
                    name: "JavaScriptEventLoop", package: "JavaScriptKit",
                    condition: .when(platforms: [.wasi])),
            ]
        ),
        .executableTarget(
            name: "IrisRunner",
            dependencies: ["Iris"]
        ),
        .executableTarget(
            name: "Breakout",
            dependencies: ["Iris"],
            path: "Examples/Breakout",
            exclude: ["README.md"]
        ),
        .executableTarget(
            name: "Snake",
            dependencies: ["Iris"],
            path: "Examples/Snake",
            exclude: ["README.md"]
        ),
        .executableTarget(
            name: "SpaceShooter",
            dependencies: ["Iris"],
            path: "Examples/SpaceShooter",
            exclude: ["README.md"],
            resources: [.copy("Resources")]
        ),
        .testTarget(
            name: "IrisTests",
            dependencies: ["Iris"]
        ),
        .testTarget(
            name: "SpaceShooterTests",
            dependencies: ["SpaceShooter"]
        ),
    ]
)
