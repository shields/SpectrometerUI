// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "CrumpetsKit",
    platforms: [.macOS("15.0"), .iOS("18.0")],
    products: [
        .library(name: "ColorCore", targets: ["ColorCore"]),
    ],
    targets: [
        .target(
            name: "ColorCore",
            publicHeadersPath: "include",
            cxxSettings: [.unsafeFlags(["-Wsign-compare"])]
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
