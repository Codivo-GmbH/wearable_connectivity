# wearable_connectivity

One Flutter API for talking to a smartwatch from the phone app:

- **iOS ↔ Apple Watch** via WatchConnectivity
- **Android ↔ Wear OS** via the Wearable Data Layer

It covers messages with optional replies, application context, user info,
file transfer with progress, and typed objects (protobuf).

**Documentation:** [packages/wearable_connectivity/README.md](packages/wearable_connectivity/README.md)
(also on [pub.dev](https://pub.dev/packages/wearable_connectivity)).

## Packages

| Package | Purpose |
|---|---|
| [`wearable_connectivity`](packages/wearable_connectivity) | App-facing API and typed objects |
| [`wearable_connectivity_platform_interface`](packages/wearable_connectivity_platform_interface) | Common interface and models |
| [`wearable_connectivity_watchos`](packages/wearable_connectivity_watchos) | iOS implementation, plus the Swift packages `WearableConnectivityKit` and `WatchObjectTransfer` for the watch app |
| [`wearable_connectivity_wearos`](packages/wearable_connectivity_wearos) | Android / Wear OS implementation, plus the Kotlin library (`wear/`) for native Wear OS apps |
| [`watch_object_builder`](packages/watch_object_builder) | `build_runner` builder: Dart and Swift classes from one `.proto` file |

## Watch side

- **Apple Watch:** a native Swift app. Add this repository as a Swift
  package (`Package.swift` at the root) and link `WearableConnectivityKit`
  or only `WatchObjectTransfer`.
- **Wear OS:** a Flutter app with the same packages as the phone, or a native
  Kotlin app with the library in `packages/wearable_connectivity_wearos/wear`.

All packages share one version; a release is the tag `vX.Y.Z`.

## Origin and credits

This project builds on two plugins by [ssttonn](https://github.com/ssttonn):

- [`flutter_watch_os_connectivity`](https://github.com/ssttonn/flutter_watch_os_connectivity)
- [`flutter_wear_os_connectivity`](https://github.com/ssttonn/flutter_wear_os_connectivity)

Codivo GmbH maintained forks of both and has now merged them into this
federated plugin, which has a new platform interface and a rewritten API.
Parts of the native code, the generator and the channel file transfer come
from those forks.

## License

BSD 3-Clause, see [LICENSE](LICENSE). The original copyright of sstonn is
kept.
