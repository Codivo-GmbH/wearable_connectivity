# wearable_connectivity

One Flutter API for talking to a smartwatch from the phone app:

- **iOS ↔ Apple Watch** via WatchConnectivity
- **Android ↔ Wear OS** via the Wearable Data Layer

It covers messages with optional replies, application context, user info,
file transfer with progress, and typed objects (protobuf).

## Install

```yaml
dependencies:
  wearable_connectivity: ^0.2.0
```

The iOS and Android implementations are endorsed and come with it.
For typed objects also add `protobuf: ^6.1.0` (the generated classes import
it), plus [`watch_object_builder`](https://pub.dev/packages/watch_object_builder)
and `build_runner` as dev dependencies.

## Requirements

- Flutter 3.47 or newer, Dart 3.12 or newer.
- iOS 15 (phone); the Swift packages for the watch app need watchOS 7.
- Android minSdk 24; the host app builds with AGP 9.1 or newer and Kotlin
  2.4 or newer (the Flutter 3.47 app template).
- `watch_object_builder`: macOS with Xcode 26 or newer.

## Packages

| Package | Purpose |
|---|---|
| [`wearable_connectivity`](https://pub.dev/packages/wearable_connectivity) | App-facing API and typed objects |
| [`wearable_connectivity_platform_interface`](https://pub.dev/packages/wearable_connectivity_platform_interface) | Common interface and models |
| [`wearable_connectivity_watchos`](https://pub.dev/packages/wearable_connectivity_watchos) | iOS implementation, plus the Swift packages `WearableConnectivityKit` and `WatchObjectTransfer` for the watch app |
| [`wearable_connectivity_wearos`](https://pub.dev/packages/wearable_connectivity_wearos) | Android / Wear OS implementation, plus the Kotlin library (`wear/`) for native Wear OS apps |
| [`watch_object_builder`](https://pub.dev/packages/watch_object_builder) | `build_runner` builder: Dart and Swift classes from one `.proto` file |

## Watch side

- **Apple Watch:** the watch app is native (Swift). It talks to the phone
  through WatchConnectivity, ideally through the Swift service
  `WearableConnectivityKit` (see "Native Apple Watch apps").
- **Wear OS:** the watch app can be a Flutter app that uses the same
  packages as the phone, or a native Kotlin app that uses the Kotlin library
  `de.codivo.wearableconnectivity` (see "Native Wear OS apps"). Both speak
  the same wire protocol.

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

// Optional target: one of devices(). Without it every call goes to one
// watch: on iOS the paired watch, on Wear OS the first reachable node with
// the app (nearby first). To reach several watches, call once per device.
final target = (await watch.devices()).firstWhere((d) => d.isAppInstalled != false);
await watch.sendMessage({'text': 'hi'}, device: target);
```

watchOS-only calls (activation state, paired watch, complication user info,
pending transfers) are on `WearableConnectivityWatchOS.instance` from
`wearable_connectivity_watchos`. Wear OS-only calls (nodes, capabilities,
data items, receiver storage target, receive directory, remote activities) are on
`WearableConnectivityWearOS.instance` from `wearable_connectivity_wearos`.

## Offer the companion app on the watch

`devices()` reports per watch whether the counterpart app is installed. On
Wear OS a button can open the app's Play Store page directly on the watch;
watchOS has no API for that, so show a hint there.

```dart
for (final device in await watch.devices()) {
  if (device.isAppInstalled != false) continue;
  // Show "Install the app on <device.name>" …
  if (watch.canOpenAppStoreOnWatch) {
    // … with a button that calls:
    await watch.openAppStoreOnWatch(device);
  }
}
```

- `canOpenAppStoreOnWatch` is `true` on Wear OS and `false` on watchOS,
  where `openAppStoreOnWatch` throws `UnsupportedError`.
- Wear OS opens `market://details?id=<applicationId>` on the watch (the phone
  and the watch app share the applicationId). For another id, e.g. a debug
  suffix or flavor, use
  `WearableConnectivityWearOS.instance.startRemoteActivity(device.id, Uri.parse('market://details?id=com.example.app'))`.
- The call completes once the request was sent to the watch, not when the app
  is installed: call `devices()` again later (e.g. when the app resumes).
  Failures throw `WatchMessageException` with `notReachable` (watch not
  connected), `remoteActivityFailed` (the watch rejected it), `timeout`
  (no answer within 10 s; the request may still have arrived), `unsupported`
  (no Wear OS Data Layer) or another Play Services status name.
- Wear OS: `devices()`, `openAppStoreOnWatch` and the Wear OS-only
  `startRemoteActivity`, `connectedNodes` and `capableNodes` work without
  `activate()` and register no listener and no capability at runtime. watchOS:
  `devices()` needs `activate()` (an activated `WCSession`).
- Wear OS: `isAppInstalled` means the watch advertises the capability
  `wearable_connectivity`. The Data Layer shows capabilities only between apps
  with the same applicationId and signing key, so another app that uses this
  package does not count. A watch app without this package declares the
  capability itself, see Wear OS → Setup.
- watchOS: there is no official way to open the App Store on the watch;
  unofficial URL schemes such as `itms-watchs://` are not supported here.

## Contract

- Maps carry JSON values without `null` (bool, num, String, List, Map with
  String keys). Keys starting with `wc_` or `wo_` are reserved.
- All streams exist from the start and do not buffer: subscribe before
  `activate()`.
- A call throws if its failure is known while it is awaited
  (`activate()`, `sendMessage` when the counterpart is not reachable,
  `sendMessageWithReply` on error or timeout). Failures that arrive later go
  to `errors`: late send errors, failed user info transfers, received files
  that could not be stored. Every file transfer ends with one terminal
  event: `completed`, `failed` or `cancelled`.
- `confirmed` on a file transfer event: the receiving app stored the file.
  Wear OS: every `completed` is confirmed (channel ack). watchOS: the
  receiver (plugin or `WearableConnectivityKit`) confirms with a reserved
  `wc_ack` message, or user info if the sender is not reachable. If that
  arrives after `completed`, one more event follows (`completed`,
  `confirmed: true`), so a filter on `isTerminal` can see two events for one
  id. A watch app without the service never confirms; "not yet" and "never"
  look the same.
- `sendMessage`, `sendMessageWithReply`, `transferUserInfo`, `transferFile`
  and `transferObject` take an optional `device`; an unknown or unreachable
  one throws `WatchMessageException` `notReachable` (Wear OS user info: the
  node needs the app but not a connection). Application context has no
  target: on Wear OS it reaches every node.
- `transferUserInfo` and `transferFile` return a transfer id; it is carried
  under the reserved key `wc_id`, so cancelling and terminal events also work
  for transfers queued by an earlier launch.
- `isReachable`: a message sent now can be delivered. watchOS: the watch app
  is in the foreground. Wear OS: a connected node has the app installed (it
  need not be running).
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

On the Apple Watch, use `connectivity.transferObject(greeting)` and
`connectivity.objects(Example_Greeting.self)` of `WearableConnectivityKit`
(see "Native Apple Watch apps"). Without the service, link
`WatchObjectTransfer` and use `WCSession.default.transferObject(greeting)`
and, inside `session(_:didReceive:)`, `try file.object(Example_Greeting.self)`.
Typed objects never appear on `fileReceived`. The example app shows both
sides ([example](https://github.com/Codivo-GmbH/wearable_connectivity/tree/main/packages/wearable_connectivity/example)).

In a native Wear OS app, declare the type with its full proto name (lite
classes do not carry it) and use the Kotlin library:

```kotlin
val greeting = ObjectType("example.Greeting", Greeting.parser())
connectivity.transferObject(greeting, value)
connectivity.objects(greeting).collect { /* … */ }
```

The native watch app talks to the plugin through WatchConnectivity, so it
must send values the Flutter standard codec can carry (no `Date`).

### Native Apple Watch apps

Add `https://github.com/Codivo-GmbH/wearable_connectivity` as a Swift package (from version 0.2.0) and link `WearableConnectivityKit`
to the watch target. `WearableConnectivity` mirrors the Dart API with
Combine publishers and `async` calls and confirms received files:

```swift
let connectivity = WearableConnectivity()
connectivity.messages.sink { message in _ = message.reply?(["ok": true]) }.store(in: &subscriptions)
connectivity.objects(Example_Greeting.self).sink { greeting in /* … */ }.store(in: &subscriptions)
try await connectivity.activate()
```

- The service is the only `WCSessionDelegate`. Set `delegate` to keep
  hand-written WatchConnectivity code: it gets every callback first, except
  the service's own confirmations. `session` exposes the `WCSession` (its
  `outstandingUserInfoTransfers` also lists confirmations).
- Received files: the delegate sees the file first and must move it inside
  the callback to keep it. A file it moved (or deleted) counts as stored and
  is confirmed; a file it left in place is moved to a folder of its own and
  published on `files` (`objects` for typed objects), owned by the
  subscriber. Move or delete it; without a subscriber it stays in the
  temporary directory.
- A message that expects a reply carries one `reply` closure, shared by the
  delegate's `replyHandler` and every subscriber: the first call wins, later
  ones return `false`. Answer every such message, or the phone times out.
- Publishers deliver on the main queue and do not buffer: subscribe before
  `activate()`.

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
`activate()` (see Contract).

| `flutter_wear_os_connectivity` | `wearable_connectivity` |
|---|---|
| `sendMessage(data, deviceId:, path:)` | `sendMessage` / `sendMessageWithReply` (`device:` or one node with the app, JSON map) |
| `messageReceived(pathURI:)` | `messageReceived` |
| `syncData` / `dataChanged` for context and user info | `updateApplicationContext` / `transferUserInfo` and their streams |
| `syncData`, `findDataItemsOnURIPath`, `deleteDataItems`, `dataChanged` | `putDataItem`, `dataItems`, `deleteDataItems`, `dataChanged` ² (JSON map, not under `/wearable_connectivity`) |
| `sendFileOverChannel(…, storage:)` | `transferFile` (+ `storage:` ²) |
| `channelTransferEvents` | `fileTransferEvents` (sender), `fileReceived` / `storedFileReceived` ² (receiver) |
| `cancelChannelTransfer` | `cancelFileTransfer` |
| `setChannelReceiveDirectory` | `setReceiveDirectory` ² |
| `getConnectedDevices`, `getLocalDevice` | `devices()`, `connectedNodes()` ², `localNode()` ² |
| `registerNewCapability`, `removeExistingCapability`, `findCapabilityByName`, `capabilityChanged` | `addLocalCapability`, `removeLocalCapability`, `capableNodes`, `watchCapability` + `capabilityChanged` ² |
| `findDeviceIdFromBluetoothAddress`, `getAllCapabilities`, `getAllDataItems` | none |

² On `WearableConnectivityWearOS.instance` (`wearable_connectivity_wearos`).

The Wear OS wire format is new (see below); fork apps and apps on this plugin
do not talk to each other. The channel file framing ("WOC2" with ack) and the
opt-in `HeadlessChannelReceiverService` are kept; the service moved to
`de.codivo.wearableconnectivity.HeadlessChannelReceiverService` and its
`pathPrefix` is now `/wearable_connectivity/file`.

## Wear OS

### Setup

- Phone app and watch app need the same applicationId and the same signing
  key, otherwise the Data Layer does not connect them.
- Every app advertises the capability `wearable_connectivity`; the library
  ships it in `res/values/wear.xml` (with `res/raw/wearable_connectivity_keep.xml`,
  so resource shrinking keeps it) and `activate()` adds it again. The static
  entry lets the phone see an installed watch app that is not running. An app
  with its own `android_wear_capabilities` array replaces the shipped one:
  include `wearable_connectivity` there, or leave it out to advertise nothing
  until `activate()`.
- A watch app without this package (e.g. an existing native app) is detected
  by `devices()` once it declares the capability in its own resources, plus a
  keep file because resource shrinking ignores `tools:keep` in `res/values/`:

```xml
<!-- res/values/wear.xml -->
<resources>
    <string-array name="android_wear_capabilities" translatable="false">
        <item>wearable_connectivity</item>
    </string-array>
</resources>

<!-- res/raw/com_example_app_keep.xml -->
<resources xmlns:tools="http://schemas.android.com/tools"
    tools:keep="@array/android_wear_capabilities" />
```

- A Wear OS app declares `<uses-feature android:name="android.hardware.type.watch" />`.
- Optional, to store files the sender sent with a storage target while the
  app is not running:

```xml
<service
    android:name="de.codivo.wearableconnectivity.HeadlessChannelReceiverService"
    android:exported="true">
    <intent-filter>
        <action android:name="com.google.android.gms.wearable.CHANNEL_EVENT" />
        <data android:scheme="wear" android:host="*"
            android:pathPrefix="/wearable_connectivity/file" />
    </intent-filter>
</service>
```

### Native Wear OS apps

The protocol lives in one Kotlin library, [`packages/wearable_connectivity_wearos/wear`](https://github.com/Codivo-GmbH/wearable_connectivity/tree/main/packages/wearable_connectivity_wearos/wear)
(`de.codivo.wearableconnectivity:wearable-connectivity`). The Flutter plugin
compiles it in. It is not on a Maven repository yet: a native app includes
it as a Gradle build from a checkout of this repository at a release tag,
for example as a git submodule:

```sh
git submodule add https://github.com/Codivo-GmbH/wearable_connectivity.git third_party/wearable_connectivity
git -C third_party/wearable_connectivity checkout v0.2.0
```

```kotlin
// settings.gradle.kts
includeBuild("third_party/wearable_connectivity/packages/wearable_connectivity_wearos/wear")
// build.gradle.kts
implementation("de.codivo.wearableconnectivity:wearable-connectivity:0.2.0")
implementation("com.google.protobuf:protobuf-javalite:4.33.1") // only for typed objects
```

```kotlin
val connectivity = WearableConnectivity.create(context) // one per process
scope.launch { connectivity.messages.collect { if (it.expectsReply) it.reply(mapOf("ok" to true)) } }
connectivity.activate()
connectivity.sendMessage(mapOf("text" to "hi"))
connectivity.sendMessage(mapOf("text" to "hi"), nodeId = connectivity.devices().first { it.isAppInstalled }.node.id)
// Phone side, no activate() needed: this app's store page on a watch without the app.
connectivity.devices().firstOrNull { !it.isAppInstalled }?.let { connectivity.openAppStoreOnWatch(it.node.id) }
// Any uri (ACTION_VIEW, CATEGORY_BROWSABLE) on a node:
connectivity.startRemoteActivity(nodeId, "market://details?id=com.example.app")
```

Sends, user info, files and `transferObject` take an optional `nodeId`; without
it they go to one node (see Wire protocol). A user info target needs the app but
no connection, so an id seen earlier (e.g. `wc_node`) also works.

The included build brings its own AGP 9.1 and Kotlin 2.4, so the app needs
the same or newer; minSdk 24. Calls are `suspend`, events are
`Flow`s that do not buffer; failures throw `MessageException`
(`notReachable`, `timeout`, `remoteActivityFailed`, Play Services status name) or
`IllegalArgumentException`. See [`example/wear_native`](https://github.com/Codivo-GmbH/wearable_connectivity/tree/main/packages/wearable_connectivity/example/wear_native).

### Wire protocol

Namespace `/wearable_connectivity`, JSON (UTF-8) bodies. Reserved keys:
`wc_id` (transfer id), `wc_name` (file name), `wc_node` (sender node, set by
the receiver), `wc_time` (sender clock, context only), `wo_type` (typed object).

| Interface | Data Layer |
|---|---|
| `sendMessage` | message `/wearable_connectivity/message` to one reachable node with the capability: the given node, else the first one, nearby first |
| `sendMessageWithReply` | message `/wearable_connectivity/message/<id>` to one node as above; reply `/wearable_connectivity/reply/<id>` |
| application context | urgent data item `/wearable_connectivity/applicationContext` with `wc_time`; received = newest item of another node |
| user info | one urgent data item `/wearable_connectivity/userInfo/<id>/<targetNode>` for one node with the capability: the given one (connected or not), else the first reachable one (nearby first), else any; the target delivers it once and deletes it |
| files, typed objects | channel `/wearable_connectivity/file/<id>/<base64url(JSON metadata with wc_id, wc_name)>` to one reachable node, chosen like messages; "WOC2" frame, `completed` after the receiver's ack |
| reachability, devices | nodes with the capability, reachable filter, local node excluded |

### Limits

- One engine (or one `WearableConnectivity` instance) per process should call
  `activate()`; several would all receive every event.
- Every send, user info and file goes to one node; there is no broadcast
  (call once per device). The application context reaches every node; the
  received one is the newest by the sender's clock.
- User info without a reachable node goes to any node with the app, possibly
  an old watch that never connects again (pass `device` to choose).
- A received context is emitted once after each launch's first `activate()`
  (watchOS emits only changes).
- Files are not queued: the receiver must be reachable, and its app running
  unless the sender set a storage target and the receiver declares the
  headless service. Messages to an app that is not running are lost.
- Message payloads up to about 100 KB; file metadata up to about 650 bytes of
  JSON (it travels in the channel path, at most 1 KiB).
- User info for a node that never connects again stays queued on the sender.
- Some watches (seen on Samsung) freeze a background app while the screen is
  off, also during an incoming file. If it stays frozen, the Data Layer closes
  the channel after about a minute: the sender gets `failed`, the receiver
  `receiveFailed` and no partial file is left. Retry large files when the
  watch app is in use.
- `activate()` on a phone without the Wear OS app throws `unsupported`
  (`isSupported()` returns `false`).
- Received typed objects are deleted once decoded.

## Origin and credits

This project builds on two plugins by [ssttonn](https://github.com/ssttonn):

- [`flutter_watch_os_connectivity`](https://github.com/ssttonn/flutter_watch_os_connectivity)
- [`flutter_wear_os_connectivity`](https://github.com/ssttonn/flutter_wear_os_connectivity)

Codivo GmbH maintained forks of both and has now merged them into this
federated plugin, which has a new platform interface and a rewritten API.
Parts of the native code, the generator and the channel file transfer come
from those forks.

## License

BSD 3-Clause, see [LICENSE](https://github.com/Codivo-GmbH/wearable_connectivity/blob/main/LICENSE). The original copyright of sstonn is
kept.
