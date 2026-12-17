## 0.2.0

- Offer the companion app on the watch: `canOpenAppStoreOnWatch` and
  `openAppStoreOnWatch(device)`. Wear OS opens the app's Play Store page on
  the watch; watchOS cannot (`false`, `UnsupportedError`). README section
  "Offer the companion app on the watch".
- Wear OS: the shipped capability survives resource shrinking in release
  builds (before, a shrunk release app was never reported as installed).

## 0.1.0

- Initial release: one app-facing API for phone ↔ watch communication,
  based on the `flutter_watch_os_connectivity` / `flutter_wear_os_connectivity`
  forks, with a rewritten API. iOS (Apple Watch) and Android (Wear OS)
  implementations endorsed.
- Typed objects: `transferObject` / `objectReceived` (protobuf), with the
  `watch_object_builder` generator and the Swift package `WatchObjectTransfer`
  for the watch side. A received object's file is deleted once decoded.
- Optional target `device` on sends, user info, files and `transferObject`.
- `WatchFileTransferEvent.confirmed`: the receiver stored the file (Wear OS
  channel ack; watchOS confirmation from the plugin or the Swift service
  `WearableConnectivityKit`). `transferObject` deletes its temporary file
  once the transfer ends.
- Requires Flutter 3.47 and Dart 3.12; Android host apps build with AGP 9.1
  and Kotlin 2.4 or newer.
