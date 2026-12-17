# wearable_connectivity_wearos

The Android (Wear OS) implementation of [`wearable_connectivity`](https://pub.dev/packages/wearable_connectivity), over the Wearable Data Layer.

This package is [endorsed](https://docs.flutter.dev/packages-and-plugins/developing-packages#endorsed-federated-plugin):
depend on [`wearable_connectivity`](https://pub.dev/packages/wearable_connectivity)
and it is included automatically. Add it directly only to use its
platform-specific API through `WearableConnectivityWearOS.instance`.

Wear OS-only calls: nodes, capabilities, data items, receiver storage target, receive directory, `startRemoteActivity` (open a uri on a watch, see [Offer the companion app on the watch](https://github.com/Codivo-GmbH/wearable_connectivity/blob/main/packages/wearable_connectivity/README.md#offer-the-companion-app-on-the-watch)). Native Wear OS apps use the Kotlin library in [`wear/`](https://github.com/Codivo-GmbH/wearable_connectivity/tree/main/packages/wearable_connectivity_wearos/wear).

Documentation: [wearable_connectivity README](https://github.com/Codivo-GmbH/wearable_connectivity/blob/main/packages/wearable_connectivity/README.md).
