## 0.2.0

- `openAppStoreOnWatch(device)` opens `market://details?id=<applicationId>`
  on the watch; `startRemoteActivity(nodeId, uri)` opens any uri there
  (`androidx.wear:wear-remote-interactions` 1.2.0). Both throw
  `WatchMessageException` (`notReachable`, `remoteActivityFailed`,
  `timeout` after 10 s, `unsupported` or a Play Services status name). Kotlin library: `startRemoteActivity` and
  `openAppStoreOnWatch`.
- `res/raw/wearable_connectivity_keep.xml` keeps the shipped
  `android_wear_capabilities` from resource shrinking; without it a release
  build advertised no capability.
- `devices`, `connectedNodes`, `capableNodes` and the remote activity calls
  work without `activate()` (now tested and documented). The Wearable
  clients are created on first use.

## 0.1.0

- Initial release: Android (Wear OS) implementation of `wearable_connectivity`
  over the Wearable Data Layer, plus the Kotlin library for native Wear OS apps.
- Every send, user info and file goes to one node: the given `device`
  (Dart) / `nodeId` (Kotlin), else the first reachable node with the app,
  nearby first. No broadcast to all nodes.
- `completed` file transfer events report `confirmed: true` (channel ack).
- Requires Flutter 3.47 and Dart 3.12; host apps build with AGP 9.1 and
  Kotlin 2.4 or newer, minSdk 24.
