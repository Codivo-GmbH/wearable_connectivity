# wearable_connectivity_platform_interface

A common platform interface for the [`wearable_connectivity`](https://pub.dev/packages/wearable_connectivity)
plugin: the `WearableConnectivityPlatform` base class and the shared models.

Apps depend on `wearable_connectivity`, not on this package. A new platform
implementation extends `WearableConnectivityPlatform` and sets itself as
`WearableConnectivityPlatform.instance`. Prefer non-breaking changes (new
methods with a default) over breaking ones; a breaking change bumps the
major version of every package (they share one version).

Contract: [wearable_connectivity README](https://github.com/Codivo-GmbH/wearable_connectivity/blob/main/packages/wearable_connectivity/README.md#contract).
