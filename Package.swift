// swift-tools-version: 5.9

// Watch-side counterpart of `transferObject` / `objectReceived`, without Flutter.
// Add this repository in Xcode (File > Add Package Dependencies) and link
// `WatchObjectTransfer` to the watch target.

import PackageDescription

let package = Package(
    name: "WatchObjectTransfer",
    platforms: [
        .watchOS("7.0"),
        .iOS("12.0"),
        .macOS("10.15"),
    ],
    products: [
        .library(name: "WatchObjectTransfer", targets: ["WatchObjectTransfer"]),
    ],
    dependencies: [
        // Lower bound = swiftProtobufVersion in packages/watch_object_builder/lib/src/tools.dart.
        .package(url: "https://github.com/apple/swift-protobuf.git", from: "1.43.0"),
    ],
    targets: [
        .target(
            name: "WatchObjectTransfer",
            dependencies: [.product(name: "SwiftProtobuf", package: "swift-protobuf")],
            path: "packages/wearable_connectivity_watchos/watchos/Sources/WatchObjectTransfer"
        ),
        .testTarget(
            name: "WatchObjectTransferTests",
            dependencies: ["WatchObjectTransfer"],
            path: "packages/wearable_connectivity_watchos/watchos/Tests/WatchObjectTransferTests"
        ),
    ]
)
