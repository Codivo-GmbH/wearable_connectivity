## 0.2.0

- `canOpenAppStoreOnWatch` is `false`; `openAppStoreOnWatch` throws
  `UnsupportedError` (no API on watchOS).

## 0.1.0

- Initial release: iOS implementation of `wearable_connectivity` on top of
  WatchConnectivity, rewritten from the `flutter_watch_os_connectivity` fork
  this project is based on. New API on the common platform interface plus the
  watchOS-only calls (activation state, paired watch, complication user info,
  pending transfers, cancelling user info transfers).
- Send errors, file transfer failures and progress now carry the transfer or
  request id; a reply is only requested when the caller waits for one.
- Dart ↔ Swift communication is generated with Pigeon from
  `pigeons/messages.dart` (typed calls and events instead of hand-written
  method channels).
- Swift package `WatchObjectTransfer` for the watch app (typed objects).
- Swift package `WearableConnectivityKit`: watch-side service that mirrors the
  Dart API (Combine, `async`), forwards every delegate callback to an
  optional app delegate and exposes the `WCSession`.
- Received files are confirmed to the sender (`wc_ack`); the transfer event
  reports it as `confirmed`.
- Optional target `device` on sends, user info and file transfers (one of
  `devices()`); anything but the paired watch throws `notReachable`.
- Requires Flutter 3.47 and Dart 3.12, iOS 15.
