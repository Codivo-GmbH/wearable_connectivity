// swift-tools-version: 5.9

// Watch side of wearable_connectivity, without Flutter. Add this repository in
// Xcode (File > Add Package Dependencies) and link `WearableConnectivityKit`
// (the full service) or only `WatchObjectTransfer` (typed objects on a plain
// `WCSession`) to the watch target.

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
        .library(name: "WearableConnectivityKit", targets: ["WearableConnectivityKit"]),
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
        // The watch-side service; builds empty outside watchOS (`#if os(watchOS)`).
        .target(
            name: "WearableConnectivityKit",
            dependencies: ["WatchObjectTransfer"],
            path: "packages/wearable_connectivity_watchos/watchos/Sources/WearableConnectivityKit"
        ),
        .testTarget(
            name: "WearableConnectivityKitTests",
            dependencies: ["WearableConnectivityKit", "WatchObjectTransfer", .product(name: "SwiftProtobuf", package: "swift-protobuf")],
            path: "packages/wearable_connectivity_watchos/watchos/Tests/WearableConnectivityKitTests"
        ),
    ]
)
