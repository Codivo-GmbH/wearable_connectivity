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
| `wearable_connectivity` | App-facing API and typed objects | in progress |
| `wearable_connectivity_platform_interface` | Common interface and models | in progress |
| `wearable_connectivity_watchos` | iOS implementation, plus the Swift package `WatchObjectTransfer` for the watch app | in progress |
| `wearable_connectivity_wearos` | Android / Wear OS implementation | planned |
| `watch_object_builder` | `build_runner` builder: Dart and Swift classes from one `.proto` file | in progress |

## Watch side

- **Apple Watch:** the watch app is native (Swift). It talks to the phone
  through WatchConnectivity. The Swift package in this repository adds typed
  object transfer.
- **Wear OS:** the watch app can be a Flutter app and use the same packages
  as the phone.

## Usage

```dart
const watch = WearableConnectivity();

// Subscribe first: queued transfers arrive right after activate().
watch.messageReceived.listen((message) {
  message.reply?.call({'ok': true}); // answer every message that expects one
});
watch.errors.listen((error) => print(error));
await watch.activate();

await watch.sendMessage({'text': 'hi'});
final reply = await watch.sendMessageWithReply({'q': 1});
final id = await watch.transferFile(file, metadata: {'name': 'log'});
```

watchOS-only calls (activation state, paired watch, complication user info,
pending transfers) are on `WearableConnectivityWatchOS.instance` from
`wearable_connectivity_watchos`.

## Contract

- Maps carry JSON values without `null` (bool, num, String, List, Map with
  String keys). Keys starting with `wc_` or `wo_` are reserved.
- All streams exist from the start and do not buffer: subscribe before
  `activate()`.
- A call throws if its failure is known while it is awaited
  (`activate()`, `sendMessage` when the counterpart is not reachable,
  `sendMessageWithReply` on error or timeout). Failures that arrive later go
  to `errors`: late send errors, failed user info transfers, received files
  that could not be stored. File transfers end with exactly one terminal
  event: `completed`, `failed` or `cancelled`.
- `transferUserInfo` and `transferFile` return a transfer id; it is carried
  under the reserved key `wc_id`, so cancelling and terminal events also work
  for transfers queued by an earlier launch.
- `isReachable`: a message sent now can be delivered. watchOS: the watch app
  is in the foreground.
- Received files belong to the caller: move or delete them.
- One Flutter engine per process should call `activate()`. On iOS the last
  one owns the session; an earlier engine's pending `activate()` may never
  complete.

## Typed objects

One `.proto` file generates the Dart class for the phone and the Swift type
for the watch (`watch_object_builder`, needs macOS with Xcode):

```yaml
# build.yaml of the Flutter app
targets:
  $default:
    builders:
      watch_object_builder:
        options:
          proto_dir: lib/proto
          swift_out: ios/WatchApp/Generated
```

```dart
await watch.transferObject(Greeting(text: 'hi'));
watch.objectReceived(Greeting.new).listen((greeting) { /* … */ });
```

On the Apple Watch, add this repository as a Swift package, link
`WatchObjectTransfer` to the watch target and use
`WCSession.default.transferObject(greeting)` and, inside
`session(_:didReceive:)`, `try file.object(Example_Greeting.self)`.
Typed objects never appear on `fileReceived`. The example app shows both
sides.

The native watch app talks to the plugin through WatchConnectivity directly,
so it must send values the Flutter standard codec can carry (no `Date`).

## Migrating from the forks

The API is new; there are no compatibility classes.

| `flutter_watch_os_connectivity` | `wearable_connectivity` |
|---|---|
| `configureAndActivateSession()` | `activate()` (completes when activated) |
| `getReachability()` | `isReachable()` |
| `sendMessage(message, replyHandler: …)` | `sendMessage` / `sendMessageWithReply` |
| `getApplicationContext()`, `applicationContextUpdated` | `applicationContext()`, `receivedApplicationContext()`, `applicationContextReceived` |
| `transferUserInfo(…, isComplication: true)` | `transferComplicationUserInfo` ¹ |
| `transferFileInfo` + `setOnProgressListener` | `transferFile` + `fileTransferEvents` |
| `fileTransferDidFinish` | terminal event on `fileTransferEvents` |
| `fileReceived` (`Pair`) | `fileReceived` (`ReceivedWatchFile`) |
| `onError` (strings) | exceptions, `errors`, `failed` events |
| `getActivateState()`, `getPairedDeviceInfo()` | `activationState()`, `pairedWatch()` ¹ |
| `getInProgressUserInfoTransfers()`, `getInProgressFileTransfers()` | `pendingUserInfoTransfers()`, `pendingFileTransfers()` ¹ |
| `dispose()` | none; the instance lives as long as the isolate |

¹ On `WearableConnectivityWatchOS.instance` (`wearable_connectivity_watchos`).

The platform channels (generated with Pigeon) are new, so the old Swift plugin and this one do not
share state. The watch side keeps using WatchConnectivity; only the reserved
metadata keys `wc_id` and `wo_type` are new on the wire (the fork used
`id`; watch apps that read it must switch to `wc_id`). Apps that activated
the session from a background isolate must make sure only one engine calls
`activate()` (see Contract). The Wear OS mapping follows with the Wear OS
package.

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
