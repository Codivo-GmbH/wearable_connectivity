/// Phone ↔ smartwatch communication: one API for iOS (Apple Watch) and
/// Android (Wear OS).
library;

import 'dart:io';

import 'package:protobuf/protobuf.dart';
import 'package:wearable_connectivity_platform_interface/wearable_connectivity_platform_interface.dart';

export 'package:wearable_connectivity_platform_interface/wearable_connectivity_platform_interface.dart'
    show
        ReceivedWatchFile,
        WatchConnectivityError,
        WatchDevice,
        WatchFileTransferEvent,
        WatchMessage,
        WatchMessageException,
        WatchReply,
        WatchTransferState;

/// The app-facing API. See [WearableConnectivityPlatform] for the contract
/// (JSON-only maps, reserved `wc_` / `wo_` keys, subscribe before [activate]).
///
/// Platform-only calls live on the implementation, e.g.
/// `WearableConnectivityWatchOS.instance` in `wearable_connectivity_watchos`
/// or `WearableConnectivityWearOS.instance` in `wearable_connectivity_wearos`.
class WearableConnectivity {
  const WearableConnectivity();

  /// Metadata key carrying the protobuf message name of a typed object.
  /// The Swift package `WatchObjectTransfer` and the Wear OS Kotlin library
  /// use the same key.
  static const objectTypeKey = 'wo_type';

  WearableConnectivityPlatform get _platform =>
      WearableConnectivityPlatform.instance;

  Future<bool> isSupported() => _platform.isSupported();
  Future<void> activate() => _platform.activate();
  Future<bool> isReachable() => _platform.isReachable();
  Stream<bool> get reachabilityChanged => _platform.reachabilityChanged;
  Future<List<WatchDevice>> devices() => _platform.devices();

  /// See [WearableConnectivityPlatform.canOpenAppStoreOnWatch].
  bool get canOpenAppStoreOnWatch => _platform.canOpenAppStoreOnWatch;

  /// Opens this app's store page on [device]; see
  /// [WearableConnectivityPlatform.openAppStoreOnWatch].
  Future<void> openAppStoreOnWatch(WatchDevice device) =>
      _platform.openAppStoreOnWatch(device);

  /// [device] picks the watch (from [devices]); see
  /// [WearableConnectivityPlatform.sendMessage] for the default.
  Future<void> sendMessage(
    Map<String, dynamic> message, {
    WatchDevice? device,
  }) => _platform.sendMessage(message, device: device);

  Future<Map<String, dynamic>> sendMessageWithReply(
    Map<String, dynamic> message, {
    Duration timeout = const Duration(seconds: 10),
    WatchDevice? device,
  }) =>
      _platform.sendMessageWithReply(message, timeout: timeout, device: device);

  Stream<WatchMessage> get messageReceived => _platform.messageReceived;

  Future<Map<String, dynamic>> applicationContext() =>
      _platform.applicationContext();
  Future<Map<String, dynamic>> receivedApplicationContext() =>
      _platform.receivedApplicationContext();
  Future<void> updateApplicationContext(Map<String, dynamic> context) =>
      _platform.updateApplicationContext(context);
  Stream<Map<String, dynamic>> get applicationContextReceived =>
      _platform.applicationContextReceived;

  Future<String> transferUserInfo(
    Map<String, dynamic> userInfo, {
    WatchDevice? device,
  }) => _platform.transferUserInfo(userInfo, device: device);
  Stream<Map<String, dynamic>> get userInfoReceived =>
      _platform.userInfoReceived;

  Future<String> transferFile(
    File file, {
    Map<String, dynamic> metadata = const {},
    WatchDevice? device,
  }) => _platform.transferFile(file, metadata: metadata, device: device);
  Future<void> cancelFileTransfer(String id) =>
      _platform.cancelFileTransfer(id);
  Stream<WatchFileTransferEvent> get fileTransferEvents =>
      _platform.fileTransferEvents;

  /// Files sent with `transferFile`. Typed objects arrive on [objectReceived]
  /// instead.
  Stream<ReceivedWatchFile> get fileReceived => _platform.fileReceived.where(
    (file) => !file.metadata.containsKey(objectTypeKey),
  );

  Stream<WatchConnectivityError> get errors => _platform.errors;

  /// Sends a protobuf [object] as a file to one watch, [device] as in
  /// [transferFile] (watchOS: queued and delivered in the background; Wear OS:
  /// sent now to one reachable node). Returns the
  /// transfer id. On the Apple Watch, read it with `objects(_:)` of
  /// `WearableConnectivityKit`, which also confirms it (`WCSessionFile.object(_:)`
  /// of `WatchObjectTransfer` alone never confirms); in a native Wear OS app
  /// with `objects(ObjectType(...))` from the Kotlin library.
  Future<String> transferObject(
    GeneratedMessage object, {
    WatchDevice? device,
  }) async {
    // The temp folder is deleted on the transfer's first terminal event.
    // shortcut: it stays if the process ends before that event; sweep old
    // `wo_` folders at start if it matters.
    final dir = await Directory.systemTemp.createTemp('wo_');
    // Listen before the call: its terminal event may arrive before it returns.
    final ended = <String>{};
    final events = fileTransferEvents
        .where((event) => event.isTerminal)
        .listen((event) => ended.add(event.id));
    void cleanUp() {
      events.cancel();
      dir.delete(recursive: true).then<void>((_) {}, onError: (_) {});
    }

    try {
      final file = await File(
        '${dir.path}/object.pb',
      ).writeAsBytes(object.writeToBuffer());
      final id = await transferFile(
        file,
        metadata: {objectTypeKey: object.info_.qualifiedMessageName},
        device: device,
      );
      if (ended.contains(id)) {
        cleanUp();
      } else {
        events.onData((event) {
          if (event.id == id) cleanUp();
        });
      }
      return id;
    } catch (_) {
      cleanUp();
      rethrow;
    }
  }

  /// Objects of type [T] sent by the counterpart; other types and plain files
  /// are skipped. Typed objects arrive only here: subscribe before
  /// [activate], or objects received meanwhile are lost. Emits an error
  /// if a file of type [T] cannot be decoded. The received file is deleted
  /// after decoding, so keep one subscription per type.
  ///
  /// Pass the generated constructor: `objectReceived(Greeting.new)`.
  Stream<T> objectReceived<T extends GeneratedMessage>(T Function() create) {
    final type = create().info_.qualifiedMessageName;
    return _platform.fileReceived
        .where((file) => file.metadata[objectTypeKey] == type)
        .asyncMap((received) async {
          try {
            return create()..mergeFromBuffer(await received.file.readAsBytes());
          } finally {
            // Both platforms store each received file in a folder of its own.
            // Best effort: a failed cleanup must not drop the object.
            await received.file.parent
                .delete(recursive: true)
                .then<void>((_) {}, onError: (_) {});
          }
        });
  }
}
