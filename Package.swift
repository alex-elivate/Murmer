// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "Murmer",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Murmer", targets: ["Murmer"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0")
    ],
    targets: [
        .executableTarget(
            name: "Murmer",
            dependencies: [
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts")
            ]
        ),
        .testTarget(
            name: "MurmerTests",
            dependencies: ["Murmer"]
        ),
    ]
)
