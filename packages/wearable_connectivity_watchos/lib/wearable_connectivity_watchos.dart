/// iOS (Apple Watch) implementation of `wearable_connectivity`.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:wearable_connectivity_platform_interface/wearable_connectivity_platform_interface.dart';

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

  final _methods = const MethodChannel(methodChannelName);
  final _events = const MethodChannel(eventChannelName);
  bool _listening = false;
  final _replies = <String, Completer<Map<String, dynamic>>>{};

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
    _events.setMethodCallHandler(_onEvent);
  }

  Stream<T> _stream<T>(StreamController<T> controller) {
    _listen();
    return controller.stream;
  }

  Future<T?> _invoke<T>(Method method, [Object? arguments]) {
    _listen();
    return _methods.invokeMethod<T>(method.name, arguments);
  }

  // --- Common interface ---

  @override
  Future<bool> isSupported() async =>
      await _invoke<bool>(Method.isSupported) ?? false;

  @override
  Future<void> activate() => _invoke(Method.activate);

  @override
  Future<bool> isReachable() async =>
      await _invoke<bool>(Method.isReachable) ?? false;

  @override
  Stream<bool> get reachabilityChanged => _stream(_reachability);

  /// At most one entry with id `"paired"`; WatchConnectivity has no name.
  @override
  Future<List<WatchDevice>> devices() async {
    final watch = await pairedWatch();
    return [
      if (watch.isPaired)
        WatchDevice(id: 'paired', isAppInstalled: watch.isWatchAppInstalled),
    ];
  }

  @override
  Future<void> sendMessage(Map<String, dynamic> message) async {
    try {
      await _invoke(Method.sendMessage, {'message': message});
    } on PlatformException catch (e) {
      throw WatchMessageException(e.code, e.message ?? '');
    }
  }

  @override
  Future<Map<String, dynamic>> sendMessageWithReply(
    Map<String, dynamic> message, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final id = _newId();
    final reply = _replies[id] = Completer<Map<String, dynamic>>();
    // A send error can arrive before the call below returns.
    reply.future.ignore();
    try {
      await _invoke(Method.sendMessage, {'message': message, 'replyId': id});
      return await reply.future.timeout(timeout,
          onTimeout: () => throw WatchMessageException(
              'timeout', 'No reply within ${timeout.inMilliseconds} ms'));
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
      _map(await _invoke(Method.applicationContext));

  @override
  Future<Map<String, dynamic>> receivedApplicationContext() async =>
      _map(await _invoke(Method.receivedApplicationContext));

  @override
  Future<void> updateApplicationContext(Map<String, dynamic> context) =>
      _invoke(Method.updateApplicationContext, {'context': context});

  @override
  Stream<Map<String, dynamic>> get applicationContextReceived =>
      _stream(_applicationContexts);

  @override
  Future<String> transferUserInfo(Map<String, dynamic> userInfo) =>
      _transferUserInfo(userInfo, complication: false);

  @override
  Stream<Map<String, dynamic>> get userInfoReceived => _stream(_userInfos);

  @override
  Future<String> transferFile(File file,
      {Map<String, dynamic> metadata = const {}}) async {
    final id = _newId();
    await _invoke(Method.transferFile, {
      'path': file.absolute.path,
      'metadata': {...metadata, transferIdKey: id},
    });
    return id;
  }

  @override
  Future<void> cancelFileTransfer(String id) =>
      _invoke(Method.cancelFileTransfer, {'id': id});

  @override
  Stream<WatchFileTransferEvent> get fileTransferEvents =>
      _stream(_fileEvents);

  /// Includes files carrying typed objects (`wo_type`); the app-facing package
  /// separates them.
  @override
  Stream<ReceivedWatchFile> get fileReceived => _stream(_files);

  @override
  Stream<WatchConnectivityError> get errors => _stream(_errors);

  // --- watchOS only ---

  Future<WatchActivationState> activationState() async =>
      WatchActivationState.values[await _invoke<int>(Method.activationState) ?? 0];

  Stream<WatchActivationState> get activationStateChanged =>
      _stream(_activationStates);

  Future<PairedWatch> pairedWatch() async =>
      _pairedWatch(await _invoke(Method.pairedWatch));

  Stream<PairedWatch> get pairedWatchChanged => _stream(_pairedWatches);

  /// Sends [userInfo] to the complication with priority. Fails on the native
  /// side if no complication is on the active watch face.
  Future<void> transferComplicationUserInfo(Map<String, dynamic> userInfo) =>
      _transferUserInfo(userInfo, complication: true);

  Future<int> remainingComplicationUserInfoTransfers() async =>
      await _invoke<int>(Method.remainingComplicationUserInfoTransfers) ?? 0;

  Future<List<WatchUserInfoTransfer>> pendingUserInfoTransfers() async =>
      _list(await _invoke(Method.pendingUserInfoTransfers), _userInfoTransfer);

  Stream<List<WatchUserInfoTransfer>> get pendingUserInfoTransfersChanged =>
      _stream(_pendingUserInfos);

  Future<void> cancelUserInfoTransfer(String id) =>
      _invoke(Method.cancelUserInfoTransfer, {'id': id});

  /// A user info transfer finished; [WatchUserInfoTransfer.error] is set if it
  /// failed (the failure is also emitted on [errors]).
  Stream<WatchUserInfoTransfer> get userInfoTransferFinished =>
      _stream(_finishedUserInfos);

  Future<List<WatchFileTransfer>> pendingFileTransfers() async =>
      _list(await _invoke(Method.pendingFileTransfers), _fileTransfer);

  Stream<List<WatchFileTransfer>> get pendingFileTransfersChanged =>
      _stream(_pendingFiles);

  // --- Internals ---

  Future<String> _transferUserInfo(Map<String, dynamic> userInfo,
      {required bool complication}) async {
    final id = _newId();
    await _invoke(Method.transferUserInfo, {
      'userInfo': {...userInfo, transferIdKey: id},
      'complication': complication,
    });
    return id;
  }

  Future<void> _onEvent(MethodCall call) async {
    final args = call.arguments;
    switch (_eventsByName[call.method]) {
      case null:
        return; // Unknown event from a newer native side.
      case Event.activationStateChanged:
        _activationStates.add(WatchActivationState.values[args as int]);
      case Event.reachabilityChanged:
        _reachability.add(args as bool);
      case Event.pairedWatchChanged:
        _pairedWatches.add(_pairedWatch(args));
      case Event.messageReceived:
        final map = args as Map;
        final replyId = map['replyId'] as String?;
        _messages.add(WatchMessage(
          data: _map(map['message']),
          reply: replyId == null
              ? null
              : (reply) async {
                  try {
                    await _invoke(Method.replyMessage,
                        {'replyId': replyId, 'reply': reply});
                  } on PlatformException catch (e) {
                    throw WatchMessageException(e.code, e.message ?? '');
                  }
                },
        ));
      case Event.messageReply:
        final map = args as Map;
        _replies.remove(map['replyId'])?.complete(_map(map['reply']));
      case Event.messageError:
        final map = args as Map;
        final code = map['code'] as String, message = map['message'] as String;
        final reply = _replies.remove(map['replyId']);
        if (reply != null) {
          reply.completeError(WatchMessageException(code, message));
        } else {
          // No awaiting caller: plain sendMessage, or the caller timed out.
          _errors.add(WatchConnectivityError(code: code, message: message));
        }
      case Event.applicationContextReceived:
        _applicationContexts.add(_map(args));
      case Event.userInfoReceived:
        _userInfos.add(_map(args)..remove(transferIdKey));
      case Event.userInfoTransferFinished:
        final transfer = _userInfoTransfer(args);
        _finishedUserInfos.add(transfer);
        if (transfer.error != null) {
          _errors.add(WatchConnectivityError(
              code: 'userInfoTransferFailed',
              message: transfer.error!,
              transferId: transfer.id));
        }
      case Event.pendingUserInfoTransfersChanged:
        _pendingUserInfos.add(_list(args, _userInfoTransfer));
      case Event.fileTransfer:
        final map = args as Map;
        _fileEvents.add(WatchFileTransferEvent(
          id: map['id'] as String,
          state: WatchTransferState.values.byName(map['state'] as String),
          progress: (map['progress'] as num?)?.toDouble(),
          error: map['error'] as String?,
        ));
      case Event.pendingFileTransfersChanged:
        _pendingFiles.add(_list(args, _fileTransfer));
      case Event.fileReceived:
        final map = args as Map;
        _files.add(ReceivedWatchFile(
          file: File(map['path'] as String),
          metadata: _map(map['metadata'])..remove(transferIdKey),
        ));
      case Event.error:
        final map = args as Map;
        _errors.add(WatchConnectivityError(
          code: map['code'] as String,
          message: map['message'] as String,
          transferId: map['transferId'] as String?,
        ));
    }
  }
}

final _eventsByName = Event.values.asNameMap();

final _random = Random.secure();

String _newId() =>
    List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();

/// Channel maps are `Map<Object?, Object?>` at every level; the API promises
/// `Map<String, dynamic>`.
Map<String, dynamic> _map(Object? value) => value == null
    ? <String, dynamic>{}
    : (value as Map).map((k, v) => MapEntry(k as String, _value(v)));

Object? _value(Object? v) => switch (v) {
      Map() => _map(v),
      List() => v.map(_value).toList(),
      _ => v,
    };

List<T> _list<T>(Object? value, T Function(Object?) convert) =>
    [for (final item in value as List? ?? const []) convert(item)];

PairedWatch _pairedWatch(Object? value) {
  final map = value as Map;
  return PairedWatch(
    isPaired: map['isPaired'] as bool,
    isWatchAppInstalled: map['isWatchAppInstalled'] as bool,
    isComplicationEnabled: map['isComplicationEnabled'] as bool,
  );
}

WatchUserInfoTransfer _userInfoTransfer(Object? value) {
  final map = value as Map;
  final userInfo = _map(map['userInfo']);
  return WatchUserInfoTransfer(
    id: userInfo.remove(transferIdKey) as String? ?? '',
    userInfo: userInfo,
    isComplication: map['isComplication'] as bool,
    isTransferring: map['isTransferring'] as bool,
    error: map['error'] as String?,
  );
}

WatchFileTransfer _fileTransfer(Object? value) {
  final map = value as Map;
  final metadata = _map(map['metadata']);
  return WatchFileTransfer(
    id: metadata.remove(transferIdKey) as String? ?? '',
    file: File(map['path'] as String),
    metadata: metadata,
    isTransferring: map['isTransferring'] as bool,
    progress: (map['progress'] as num?)?.toDouble(),
  );
}
