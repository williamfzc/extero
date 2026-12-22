// swift-tools-version: 6.0
// Package manifest for Extero: zero-dependency macOS sensing core, probes, CLI/MCP, and menu bar app.

import PackageDescription

let package = Package(
    name: "Extero",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ExteroCore", targets: ["ExteroCore"]),
        .library(name: "ExteroSensors", targets: ["ExteroSensors"]),
        .executable(name: "extero", targets: ["ExteroCLI"]),
        .executable(name: "ExteroApp", targets: ["ExteroApp"])
    ],
    targets: [
        .target(
            name: "ExteroCore"
        ),
        .target(
            name: "ExteroSensors",
            dependencies: ["ExteroCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreMotion"),
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "ExteroCLI",
            dependencies: ["ExteroCore", "ExteroSensors"]
        ),
        .executableTarget(
            name: "ExteroApp",
            dependencies: ["ExteroCore", "ExteroSensors"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "ExteroCoreTests",
            dependencies: ["ExteroCore"]
        )
    ]
)
