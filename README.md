# wearable_connectivity

One Flutter API for talking to a smartwatch from the phone app:

- **iOS ↔ Apple Watch** via WatchConnectivity
- **Android ↔ Wear OS** via the Wearable Data Layer

It covers messages with optional replies, application context, user info,
file transfer with progress, and typed objects (protobuf).

> Work in progress. Nothing is published on pub.dev yet.

## Packages

| Package | Purpose | Status |
|---|---|---|
| `wearable_connectivity` | App-facing API and typed objects | planned |
| `wearable_connectivity_platform_interface` | Common interface and models | planned |
| `wearable_connectivity_watchos` | iOS implementation, plus the Swift package `WatchObjectTransfer` for the watch app | planned |
| `wearable_connectivity_wearos` | Android / Wear OS implementation | planned |
| `watch_object_builder` | `build_runner` builder: Dart and Swift classes from one `.proto` file | planned |

## Watch side

- **Apple Watch:** the watch app is native (Swift). It talks to the phone
  through WatchConnectivity. The Swift package in this repository adds typed
  object transfer.
- **Wear OS:** the watch app can be a Flutter app and use the same packages
  as the phone.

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
