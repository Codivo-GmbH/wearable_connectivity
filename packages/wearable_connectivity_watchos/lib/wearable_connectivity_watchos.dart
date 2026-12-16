/// iOS (Apple Watch) implementation of `wearable_connectivity`.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:wearable_connectivity_platform_interface/wearable_connectivity_platform_interface.dart';

import 'src/messages.g.dart';
import 'src/models.dart';
import 'src/protocol.dart';

export 'src/models.dart';

/// WatchConnectivity on iOS. Registered automatically as
/// [WearableConnectivityPlatform.instance]; use [WearableConnectivityWatchOS.instance]
/// for the watchOS-only API.
class WearableConnectivityWatchOS extends WearableConnectivityPlatform {
  WearableConnectivityWatchOS._();

  /// Creates a separate instance; production code uses [instance].
  @visibleForTesting
  WearableConnectivityWatchOS.forTesting();

  /// The one instance of this isolate.
  static final WearableConnectivityWatchOS instance =
      WearableConnectivityWatchOS._();

  /// Called by the Flutter plugin registrant.
  static void registerWith() {
    WearableConnectivityPlatform.instance = instance;
  }

  final _api = WatchHostApi();
  bool _listening = false;
  final _replies = <String, Completer<Map<String, dynamic>>>{};

  /// Own file transfers whose confirmation is still open. Removed once
  /// confirmed or ended without completion.
  // shortcut: completed transfers never confirmed stay forever; cap the map if it matters.
  final _confirmations = <String, _Confirmation>{};

  final _reachability = StreamController<bool>.broadcast();
  final _messages = StreamController<WatchMessage>.broadcast();
  final _applicationContexts =
      StreamController<Map<String, dynamic>>.broadcast();
  final _userInfos = StreamController<Map<String, dynamic>>.broadcast();
  final _fileEvents = StreamController<WatchFileTransferEvent>.broadcast();
  final _files = StreamController<ReceivedWatchFile>.broadcast();
  final _errors = StreamController<WatchConnectivityError>.broadcast();
  final _activationStates = StreamController<WatchActivationState>.broadcast();
  final _pairedWatches = StreamController<PairedWatch>.broadcast();
  final _pendingUserInfos =
      StreamController<List<WatchUserInfoTransfer>>.broadcast();
  final _finishedUserInfos =
      StreamController<WatchUserInfoTransfer>.broadcast();
  final _pendingFiles = StreamController<List<WatchFileTransfer>>.broadcast();

  // The handler is set on first use, not in the constructor: registerWith
  // runs before the services binding exists.
  void _listen() {
    if (_listening) return;
    _listening = true;
    WatchEventsApi.setUp(_Events(this));
  }

  Stream<T> _stream<T>(StreamController<T> controller) {
    _listen();
    return controller.stream;
  }

  /// Every native call goes through here, so events (e.g. message replies)
  /// are received even without a stream subscription.
  WatchHostApi get _host {
    _listen();
    return _api;
  }

  // --- Common interface ---

  @override
  Future<bool> isSupported() => _host.isSupported();

  @override
  Future<void> activate() => _host.activate();

  @override
  Future<bool> isReachable() => _host.isReachable();

  @override
  Stream<bool> get reachabilityChanged => _stream(_reachability);

  /// At most one entry with id `"paired"`; WatchConnectivity has no name.
  @override
  Future<List<WatchDevice>> devices() async {
    final watch = await pairedWatch();
    return [
      if (watch.isPaired)
        WatchDevice(id: _pairedId, isAppInstalled: watch.isWatchAppInstalled),
    ];
  }

  @override
  Future<void> sendMessage(
    Map<String, dynamic> message, {
    WatchDevice? device,
  }) async {
    _requirePaired(device);
    try {
      await _host.sendMessage(message, null);
    } on PlatformException catch (e) {
      throw WatchMessageException(e.code, e.message ?? '');
    }
  }

  @override
  Future<Map<String, dynamic>> sendMessageWithReply(
    Map<String, dynamic> message, {
    Duration timeout = const Duration(seconds: 10),
    WatchDevice? device,
  }) async {
    _requirePaired(device);
    final id = _newId();
    final reply = _replies[id] = Completer<Map<String, dynamic>>();
    // A send error can arrive before the call below returns.
    reply.future.ignore();
    try {
      await _host.sendMessage(message, id);
      return await reply.future.timeout(
        timeout,
        onTimeout: () => throw WatchMessageException(
          'timeout',
          'No reply within ${timeout.inMilliseconds} ms',
        ),
      );
    } on PlatformException catch (e) {
      throw WatchMessageException(e.code, e.message ?? '');
    } finally {
      _replies.remove(id);
    }
  }

  @override
  Stream<WatchMessage> get messageReceived => _stream(_messages);

  @override
  Future<Map<String, dynamic>> applicationContext() async =>
      _map(await _host.applicationContext());

  @override
  Future<Map<String, dynamic>> receivedApplicationContext() async =>
      _map(await _host.receivedApplicationContext());

  @override
  Future<void> updateApplicationContext(Map<String, dynamic> context) =>
      _host.updateApplicationContext(context);

  @override
  Stream<Map<String, dynamic>> get applicationContextReceived =>
      _stream(_applicationContexts);

  @override
  Future<String> transferUserInfo(
    Map<String, dynamic> userInfo, {
    WatchDevice? device,
  }) async {
    _requirePaired(device);
    return _transferUserInfo(userInfo, complication: false);
  }

  @override
  Stream<Map<String, dynamic>> get userInfoReceived => _stream(_userInfos);

  @override
  Future<String> transferFile(
    File file, {
    Map<String, dynamic> metadata = const {},
    WatchDevice? device,
  }) async {
    _requirePaired(device);
    final id = _newId();
    // Before the call: its events (and the ack) may arrive before it returns.
    _confirmations[id] = _Confirmation.open;
    try {
      await _host.transferFile(file.absolute.path, {
        ...metadata,
        transferIdKey: id,
      });
    } catch (_) {
      _confirmations.remove(id);
      rethrow;
    }
    return id;
  }

  @override
  Future<void> cancelFileTransfer(String id) => _host.cancelFileTransfer(id);

  @override
  Stream<WatchFileTransferEvent> get fileTransferEvents => _stream(_fileEvents);

  /// Includes files carrying typed objects (`wo_type`); the app-facing package
  /// separates them.
  @override
  Stream<ReceivedWatchFile> get fileReceived => _stream(_files);

  @override
  Stream<WatchConnectivityError> get errors => _stream(_errors);

  // --- watchOS only ---

  Future<WatchActivationState> activationState() async =>
      WatchActivationState.values[await _host.activationState()];

  Stream<WatchActivationState> get activationStateChanged =>
      _stream(_activationStates);

  Future<PairedWatch> pairedWatch() async =>
      _pairedWatch(await _host.pairedWatch());

  Stream<PairedWatch> get pairedWatchChanged => _stream(_pairedWatches);

  /// Sends [userInfo] to the complication with priority. Fails on the native
  /// side if no complication is on the active watch face.
  Future<void> transferComplicationUserInfo(Map<String, dynamic> userInfo) =>
      _transferUserInfo(userInfo, complication: true);

  Future<int> remainingComplicationUserInfoTransfers() =>
      _host.remainingComplicationUserInfoTransfers();

  Future<List<WatchUserInfoTransfer>> pendingUserInfoTransfers() async =>
      (await _host.pendingUserInfoTransfers()).map(_userInfoTransfer).toList();

  Stream<List<WatchUserInfoTransfer>> get pendingUserInfoTransfersChanged =>
      _stream(_pendingUserInfos);

  Future<void> cancelUserInfoTransfer(String id) =>
      _host.cancelUserInfoTransfer(id);

  /// A user info transfer finished; [WatchUserInfoTransfer.error] is set if it
  /// failed (the failure is also emitted on [errors]).
  Stream<WatchUserInfoTransfer> get userInfoTransferFinished =>
      _stream(_finishedUserInfos);

  Future<List<WatchFileTransfer>> pendingFileTransfers() async =>
      (await _host.pendingFileTransfers()).map(_fileTransfer).toList();

  Stream<List<WatchFileTransfer>> get pendingFileTransfersChanged =>
      _stream(_pendingFiles);

  // --- Internals ---

  /// The id of the one entry of [devices].
  static const _pairedId = 'paired';

  /// WatchConnectivity talks only to the paired watch.
  void _requirePaired(WatchDevice? device) {
    if (device != null && device.id != _pairedId) {
      throw WatchMessageException(
        'notReachable',
        'Unknown device ${device.id}; only "$_pairedId" exists',
      );
    }
  }

  Future<String> _transferUserInfo(
    Map<String, dynamic> userInfo, {
    required bool complication,
  }) async {
    final id = _newId();
    await _host.transferUserInfo({
      ...userInfo,
      transferIdKey: id,
    }, complication);
    return id;
  }
}

/// Native events, fed into the streams of [_watch].
class _Events implements WatchEventsApi {
  _Events(this._watch);

  final WearableConnectivityWatchOS _watch;

  @override
  Future<void> activationStateChanged(int state) async =>
      _watch._activationStates.add(WatchActivationState.values[state]);

  @override
  Future<void> reachabilityChanged(bool isReachable) async =>
      _watch._reachability.add(isReachable);

  @override
  Future<void> pairedWatchChanged(PairedWatchMessage watch) async =>
      _watch._pairedWatches.add(_pairedWatch(watch));

  @override
  Future<void> messageReceived(
    Map<String, Object?> message,
    String? replyId,
  ) async {
    _watch._messages.add(
      WatchMessage(
        data: _map(message),
        reply: replyId == null
            ? null
            : (reply) async {
                try {
                  await _watch._host.replyMessage(replyId, reply);
                } on PlatformException catch (e) {
                  throw WatchMessageException(e.code, e.message ?? '');
                }
              },
      ),
    );
  }

  @override
  Future<void> messageReply(String replyId, Map<String, Object?> reply) async =>
      _watch._replies.remove(replyId)?.complete(_map(reply));

  @override
  Future<void> messageError(
    String code,
    String message,
    String? replyId,
  ) async {
    final reply = _watch._replies.remove(replyId);
    if (reply != null) {
      reply.completeError(WatchMessageException(code, message));
    } else {
      // No awaiting caller: plain sendMessage, or the caller timed out.
      _watch._errors.add(WatchConnectivityError(code: code, message: message));
    }
  }

  @override
  Future<void> applicationContextReceived(Map<String, Object?> context) async =>
      _watch._applicationContexts.add(_map(context));

  @override
  Future<void> userInfoReceived(Map<String, Object?> userInfo) async =>
      _watch._userInfos.add(_map(userInfo)..remove(transferIdKey));

  @override
  Future<void> userInfoTransferFinished(
    UserInfoTransferMessage transfer,
  ) async {
    final finished = _userInfoTransfer(transfer);
    _watch._finishedUserInfos.add(finished);
    if (finished.error != null) {
      _watch._errors.add(
        WatchConnectivityError(
          code: 'userInfoTransferFailed',
          message: finished.error!,
          transferId: finished.id,
        ),
      );
    }
  }

  @override
  Future<void> pendingUserInfoTransfersChanged(
    List<UserInfoTransferMessage> transfers,
  ) async =>
      _watch._pendingUserInfos.add(transfers.map(_userInfoTransfer).toList());

  @override
  Future<void> fileTransfer(
    String id,
    TransferStateMessage state,
    double? progress,
    String? error,
  ) async {
    final confirmations = _watch._confirmations;
    var confirmed = false;
    switch (state) {
      case TransferStateMessage.inProgress:
        break;
      case TransferStateMessage.completed:
        confirmed = confirmations[id] == _Confirmation.confirmed;
        if (confirmed) {
          confirmations.remove(id);
        } else if (confirmations.containsKey(id)) {
          confirmations[id] = _Confirmation.completed;
        }
      case TransferStateMessage.failed || TransferStateMessage.cancelled:
        confirmations.remove(id);
    }
    _watch._fileEvents.add(
      WatchFileTransferEvent(
        id: id,
        state: WatchTransferState.values.byName(state.name),
        progress: progress,
        error: error,
        confirmed: confirmed,
      ),
    );
  }

  /// Before `completed` the confirmation waits for it; after it one more
  /// `completed` event follows. Unknown, ended or confirmed ids are ignored.
  @override
  Future<void> fileTransferConfirmed(String id) async {
    final confirmations = _watch._confirmations;
    switch (confirmations[id]) {
      case _Confirmation.open:
        confirmations[id] = _Confirmation.confirmed;
      case _Confirmation.completed:
        confirmations.remove(id);
        _watch._fileEvents.add(
          WatchFileTransferEvent(
            id: id,
            state: WatchTransferState.completed,
            progress: 1,
            confirmed: true,
          ),
        );
      case _Confirmation.confirmed || null:
        break;
    }
  }

  @override
  Future<void> pendingFileTransfersChanged(
    List<FileTransferMessage> transfers,
  ) async => _watch._pendingFiles.add(transfers.map(_fileTransfer).toList());

  @override
  Future<void> fileReceived(String path, Map<String, Object?> metadata) async =>
      _watch._files.add(
        ReceivedWatchFile(
          file: File(path),
          metadata: _map(metadata)..remove(transferIdKey),
        ),
      );

  @override
  Future<void> error(String code, String message, String? transferId) async =>
      _watch._errors.add(
        WatchConnectivityError(
          code: code,
          message: message,
          transferId: transferId,
        ),
      );
}

/// Where an own file transfer stands while its confirmation is open.
enum _Confirmation {
  /// No terminal event and no confirmation yet.
  open,

  /// Confirmed before its `completed` event.
  confirmed,

  /// `completed` was emitted unconfirmed.
  completed,
}

final _random = Random.secure();

String _newId() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

/// Nested channel maps are `Map<Object?, Object?>`; the API promises
/// `Map<String, dynamic>`.
Map<String, dynamic> _map(Map<Object?, Object?> value) =>
    value.map((k, v) => MapEntry(k as String, _value(v)));

Object? _value(Object? v) => switch (v) {
  Map() => _map(v),
  List() => v.map(_value).toList(),
  _ => v,
};

PairedWatch _pairedWatch(PairedWatchMessage watch) => PairedWatch(
  isPaired: watch.isPaired,
  isWatchAppInstalled: watch.isWatchAppInstalled,
  isComplicationEnabled: watch.isComplicationEnabled,
);

WatchUserInfoTransfer _userInfoTransfer(UserInfoTransferMessage transfer) {
  final userInfo = _map(transfer.userInfo);
  return WatchUserInfoTransfer(
    id: userInfo.remove(transferIdKey) as String? ?? '',
    userInfo: userInfo,
    isComplication: transfer.isComplication,
    isTransferring: transfer.isTransferring,
    error: transfer.error,
  );
}

WatchFileTransfer _fileTransfer(FileTransferMessage transfer) {
  final metadata = _map(transfer.metadata);
  return WatchFileTransfer(
    id: metadata.remove(transferIdKey) as String? ?? '',
    file: File(transfer.path),
    metadata: metadata,
    isTransferring: transfer.isTransferring,
    progress: transfer.progress,
  );
}
