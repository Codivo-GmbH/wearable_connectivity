// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "wearable_connectivity_watchos",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "wearable-connectivity-watchos", targets: ["wearable_connectivity_watchos"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "wearable_connectivity_watchos",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ],
            resources: [
                .process("PrivacyInfo.xcprivacy")
            ]
        )
    ]
)
