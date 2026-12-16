# wearable_connectivity_watchos

The iOS (Apple Watch) implementation of [`wearable_connectivity`](https://pub.dev/packages/wearable_connectivity), on top of WatchConnectivity.

This package is [endorsed](https://docs.flutter.dev/packages-and-plugins/developing-packages#endorsed-federated-plugin):
depend on [`wearable_connectivity`](https://pub.dev/packages/wearable_connectivity)
and it is included automatically. Add it directly only to use its
platform-specific API through `WearableConnectivityWatchOS.instance`.

watchOS-only calls: activation state, paired watch, complication user info, pending transfers, cancelling user info transfers. The watch app uses the Swift packages `WearableConnectivityKit` / `WatchObjectTransfer` from the [repository root](https://github.com/Codivo-GmbH/wearable_connectivity) (Swift Package Manager, release tag `v` + this package's version).

Documentation: [wearable_connectivity README](https://github.com/Codivo-GmbH/wearable_connectivity/blob/main/packages/wearable_connectivity/README.md).
