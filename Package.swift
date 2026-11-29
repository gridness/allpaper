// swift-tools-version: 6.0
// SPDX-License-Identifier: MPL-2.0

import PackageDescription

let package = Package(
    name: "Allpaper",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "AllpaperApp", targets: ["AllpaperApp"]),
        .executable(name: "allpaper", targets: ["AllpaperCLI"]),
    ],
    targets: [
        .target(name: "AllpaperControl"),
        .executableTarget(name: "AllpaperApp", dependencies: ["AllpaperControl"]),
        .executableTarget(name: "AllpaperCLI", dependencies: ["AllpaperControl"]),
    ]
)
