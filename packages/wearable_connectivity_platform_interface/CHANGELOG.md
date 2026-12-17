## 0.2.0

- `canOpenAppStoreOnWatch` (default `false`) and `openAppStoreOnWatch`
  (default `UnsupportedError`).

## 0.1.0

- Initial release: a new common platform interface for `wearable_connectivity`
  (messages with optional reply, application context, user info, file
  transfer with progress and cancel, reachability, devices, error stream).
  Replaces `flutter_smart_watch_platform_interface` used by the
  `flutter_watch_os_connectivity` / `flutter_wear_os_connectivity` plugins
  this project is based on. Reserved key `wc_node` (sender node on Wear OS).
- Optional target `device` on `sendMessage`, `sendMessageWithReply`,
  `transferUserInfo` and `transferFile`.
- `WatchFileTransferEvent.confirmed`: the receiving app stored the file.
- Requires Dart 3.12.
