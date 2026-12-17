/// Android (Wear OS) implementation of `wearable_connectivity`.
///
/// On Wear OS the same package runs on the phone and on the watch: each side
/// talks to the other over the Wearable Data Layer.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:wearable_connectivity_platform_interface/wearable_connectivity_platform_interface.dart';

import 'src/messages.g.dart';
import 'src/models.dart';

export 'src/models.dart';

/// The Wearable Data Layer on Android and Wear OS. Registered automatically as
/// [WearableConnectivityPlatform.instance]; use [WearableConnectivityWearOS.instance]
/// for the Wear OS-only API.
class WearableConnectivityWearOS extends WearableConnectivityPlatform {
  WearableConnectivityWearOS._();

  /// Creates a separate instance; production code uses [instance].
  @visibleForTesting
  WearableConnectivityWearOS.forTesting();

  /// The one instance of this isolate.
  static final WearableConnectivityWearOS instance =
      WearableConnectivityWearOS._();

  /// Called by the Flutter plugin registrant.
  static void registerWith() {
    WearableConnectivityPlatform.instance = instance;
  }

  final _api = WearHostApi();
  bool _listening = false;

  final _reachability = StreamController<bool>.broadcast();
  final _messages = StreamController<WatchMessage>.broadcast();
  final _applicationContexts =
      StreamController<Map<String, dynamic>>.broadcast();
  final _userInfos = StreamController<Map<String, dynamic>>.broadcast();
  final _fileEvents = StreamController<WatchFileTransferEvent>.broadcast();
  final _files = StreamController<ReceivedWatchFile>.broadcast();
  final _storedFiles = StreamController<StoredWearFile>.broadcast();
  final _errors = StreamController<WatchConnectivityError>.broadcast();
  final _capabilities = StreamController<WearCapabilityChange>.broadcast();
  final _dataChanges = StreamController<WearDataItemChange>.broadcast();

  // The handler is set on first use, not in the constructor: registerWith
  // runs before the services binding exists.
  void _listen() {
    if (_listening) return;
    _listening = true;
    WearEventsApi.setUp(_Events(this));
  }

  Stream<T> _stream<T>(StreamController<T> controller) {
    _listen();
    return controller.stream;
  }

  /// Every native call goes through here, so events are received even without
  /// a stream subscription.
  WearHostApi get _host {
    _listen();
    return _api;
  }

  /// Maps `invalidArgument` to [ArgumentError]; with [message], every other
  /// code to [WatchMessageException].
  Future<T> _guard<T>(Future<T> call, {bool message = false}) async {
    try {
      return await call;
    } on PlatformException catch (e) {
      if (e.code == 'invalidArgument') throw ArgumentError(e.message);
      if (message) throw WatchMessageException(e.code, e.message ?? '');
      rethrow;
    }
  }

  // --- Common interface ---

  @override
  Future<bool> isSupported() => _guard(_host.isSupported());

  @override
  Future<void> activate() => _guard(_host.activate());

  @override
  Future<bool> isReachable() => _guard(_host.isReachable());

  @override
  Stream<bool> get reachabilityChanged => _stream(_reachability);

  @override
  Future<List<WatchDevice>> devices() async => [
    for (final node in await _guard(_host.devices()))
      WatchDevice(
        id: node.id,
        name: node.displayName,
        isAppInstalled: node.isAppInstalled,
      ),
  ];

  @override
  Future<void> sendMessage(
    Map<String, dynamic> message, {
    WatchDevice? device,
  }) => _guard(_host.sendMessage(message, device?.id), message: true);

  @override
  Future<Map<String, dynamic>> sendMessageWithReply(
    Map<String, dynamic> message, {
    Duration timeout = const Duration(seconds: 10),
    WatchDevice? device,
  }) async => _map(
    await _guard(
      _host.sendMessageWithReply(message, timeout.inMilliseconds, device?.id),
      message: true,
    ),
  );

  @override
  Stream<WatchMessage> get messageReceived => _stream(_messages);

  /// `true`: the Play Store opens on the watch, see [openAppStoreOnWatch].
  @override
  bool get canOpenAppStoreOnWatch => true;

  /// Opens `market://details?id=<applicationId>` on [device]. Completion and
  /// errors: [WearableConnectivityPlatform.openAppStoreOnWatch].
  @override
  Future<void> openAppStoreOnWatch(WatchDevice device) =>
      _guard(_host.openAppStoreOnWatch(device.id), message: true);

  @override
  Future<Map<String, dynamic>> applicationContext() async =>
      _map(await _guard(_host.applicationContext()));

  @override
  Future<Map<String, dynamic>> receivedApplicationContext() async =>
      _map(await _guard(_host.receivedApplicationContext()));

  @override
  Future<void> updateApplicationContext(Map<String, dynamic> context) =>
      _guard(_host.updateApplicationContext(context));

  @override
  Stream<Map<String, dynamic>> get applicationContextReceived =>
      _stream(_applicationContexts);

  @override
  Future<String> transferUserInfo(
    Map<String, dynamic> userInfo, {
    WatchDevice? device,
  }) => _guard(_host.transferUserInfo(userInfo, device?.id), message: true);

  @override
  Stream<Map<String, dynamic>> get userInfoReceived => _stream(_userInfos);

  /// With [storage] the receiver stores the file in its shared storage and
  /// emits it on [storedFileReceived] instead of [fileReceived].
  @override
  Future<String> transferFile(
    File file, {
    Map<String, dynamic> metadata = const {},
    WatchDevice? device,
    WearFileStorage? storage,
  }) => _guard(
    _host.transferFile(
      file.absolute.path,
      metadata,
      storage == null
          ? null
          : WearFileStorageMessage(
              relativePath: storage.relativePath,
              fileName: storage.fileName,
            ),
      device?.id,
    ),
    message: true,
  );

  @override
  Future<void> cancelFileTransfer(String id) =>
      _guard(_host.cancelFileTransfer(id));

  @override
  Stream<WatchFileTransferEvent> get fileTransferEvents => _stream(_fileEvents);

  @override
  Stream<ReceivedWatchFile> get fileReceived => _stream(_files);

  @override
  Stream<WatchConnectivityError> get errors => _stream(_errors);

  // --- Wear OS only ---

  /// Opens [uri] (`ACTION_VIEW`, `CATEGORY_BROWSABLE`) on the connected node
  /// [nodeId], e.g. `market://details?id=com.example.app` for an app with
  /// another id (debug suffix, flavor). Needs no [activate]. Completion and
  /// errors: [WearableConnectivityPlatform.openAppStoreOnWatch].
  Future<void> startRemoteActivity(String nodeId, Uri uri) => _guard(
    _host.startRemoteActivity(nodeId, uri.toString()),
    message: true,
  );

  Future<List<WearNode>> connectedNodes() async =>
      (await _guard(_host.connectedNodes())).map(_node).toList();

  Future<WearNode> localNode() async => _node(await _guard(_host.localNode()));

  Future<void> addLocalCapability(String name) =>
      _guard(_host.addLocalCapability(name));

  Future<void> removeLocalCapability(String name) =>
      _guard(_host.removeLocalCapability(name));

  Future<List<WearNode>> capableNodes(String name) async =>
      (await _guard(_host.capableNodes(name))).map(_node).toList();

  /// Emits changes of capability [name] on [capabilityChanged].
  Future<void> watchCapability(String name) =>
      _guard(_host.watchCapability(name));

  Stream<WearCapabilityChange> get capabilityChanged => _stream(_capabilities);

  Future<void> putDataItem(String path, Map<String, dynamic> data) =>
      _guard(_host.putDataItem(path, data));

  Future<List<WearDataItem>> dataItems(String path) async => [
    for (final item in await _guard(_host.dataItems(path)))
      WearDataItem(nodeId: item.nodeId, path: item.path, data: _map(item.data)),
  ];

  /// Returns the number of deleted items.
  Future<int> deleteDataItems(String path) =>
      _guard(_host.deleteDataItems(path));

  Stream<WearDataItemChange> get dataChanged => _stream(_dataChanges);

  /// Files sent with a [WearFileStorage] in [transferFile].
  Stream<StoredWearFile> get storedFileReceived => _stream(_storedFiles);

  /// Where received files ([fileReceived]) are stored.
  Future<void> setReceiveDirectory(Directory directory) =>
      _guard(_host.setReceiveDirectory(directory.absolute.path));
}

/// Native events, fed into the streams of [_wear].
class _Events implements WearEventsApi {
  _Events(this._wear);

  final WearableConnectivityWearOS _wear;

  @override
  Future<void> reachabilityChanged(bool isReachable) async =>
      _wear._reachability.add(isReachable);

  @override
  Future<void> messageReceived(
    Map<String, Object?> message,
    String? replyId,
  ) async => _wear._messages.add(
    WatchMessage(
      data: _map(message),
      reply: replyId == null
          ? null
          : (reply) => _wear._guard(
              _wear._host.replyMessage(replyId, reply),
              message: true,
            ),
    ),
  );

  @override
  Future<void> applicationContextReceived(Map<String, Object?> context) async =>
      _wear._applicationContexts.add(_map(context));

  @override
  Future<void> userInfoReceived(Map<String, Object?> userInfo) async =>
      _wear._userInfos.add(_map(userInfo));

  @override
  Future<void> fileTransfer(
    String id,
    TransferStateMessage state,
    double? progress,
    String? error,
  ) async => _wear._fileEvents.add(
    WatchFileTransferEvent(
      id: id,
      state: WatchTransferState.values.byName(state.name),
      progress: progress,
      error: error,
      // The core reports completed only after the receiver's ack.
      confirmed: state == TransferStateMessage.completed,
    ),
  );

  @override
  Future<void> fileReceived(String path, Map<String, Object?> metadata) async =>
      _wear._files.add(
        ReceivedWatchFile(file: File(path), metadata: _map(metadata)),
      );

  @override
  Future<void> storedFileReceived(
    String uri,
    Map<String, Object?> metadata,
  ) async => _wear._storedFiles.add(
    StoredWearFile(uri: Uri.parse(uri), metadata: _map(metadata)),
  );

  @override
  Future<void> capabilityChanged(
    String name,
    List<WearNodeMessage> nodes,
  ) async => _wear._capabilities.add(
    WearCapabilityChange(name: name, nodes: nodes.map(_node).toList()),
  );

  @override
  Future<void> dataChanged(
    String nodeId,
    String path,
    Map<String, Object?>? data,
    bool deleted,
  ) async => _wear._dataChanges.add(
    WearDataItemChange(
      nodeId: nodeId,
      path: path,
      data: data == null ? null : _map(data),
      deleted: deleted,
    ),
  );

  @override
  Future<void> error(String code, String message, String? transferId) async =>
      _wear._errors.add(
        WatchConnectivityError(
          code: code,
          message: message,
          transferId: transferId,
        ),
      );
}

WearNode _node(WearNodeMessage node) => WearNode(
  id: node.id,
  displayName: node.displayName,
  isNearby: node.isNearby,
);

/// Nested channel maps are `Map<Object?, Object?>`; the API promises
/// `Map<String, dynamic>`.
Map<String, dynamic> _map(Map<Object?, Object?> value) =>
    value.map((k, v) => MapEntry(k as String, _value(v)));

Object? _value(Object? v) => switch (v) {
  Map() => _map(v),
  List() => v.map(_value).toList(),
  _ => v,
};
