// swift-tools-version: 6.0
// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import PackageDescription

let package = Package(
    name: "Allpaper",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "AllpaperApp", targets: ["AllpaperApp"]),
        .executable(name: "allpaper", targets: ["AllpaperCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.7.0"),
    ],
    targets: [
        .target(name: "AllpaperControl"),
        .executableTarget(
            name: "AllpaperApp",
            dependencies: [
                "AllpaperControl",
                .product(name: "Sparkle", package: "Sparkle"),
            ]
        ),
        .executableTarget(name: "AllpaperCLI", dependencies: ["AllpaperControl"]),
    ]
)
