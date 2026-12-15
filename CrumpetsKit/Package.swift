// swift-tools-version: 6.4

// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import PackageDescription

let package = Package(
    name: "CrumpetsKit",
    platforms: [.macOS("15.0"), .iOS("26.0")],
    products: [
        .library(name: "ColorCore", targets: ["ColorCore"]),
        .library(name: "Y2", targets: ["Y2"]),
    ],
    targets: [
        .target(
            name: "ColorCore",
            publicHeadersPath: "include",
            cxxSettings: [.unsafeFlags(["-Wsign-compare"])]
        ),
        .target(
            name: "CY2IOKit",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation"),
                .linkedFramework("SystemExtensions", .when(platforms: [.iOS])),
            ]
        ),
        .target(
            name: "Y2",
            dependencies: ["ColorCore", "CY2IOKit"],
            exclude: ["API.md"],
            swiftSettings: [.interoperabilityMode(.Cxx)]
        ),
        .testTarget(
            name: "Y2Tests",
            dependencies: ["Y2"],
            swiftSettings: [.interoperabilityMode(.Cxx)]
        ),
        .testTarget(
            name: "ColorCoreTests",
            dependencies: ["ColorCore"],
            resources: [
                .copy("Resources/CIE_illum_LEDs_1nm.csv"),
                .copy("Resources/Sun.csv"),
            ],
            swiftSettings: [.interoperabilityMode(.Cxx)]
        ),
    ],
    swiftLanguageModes: [.v6],
    cxxLanguageStandard: .cxx2b
)
