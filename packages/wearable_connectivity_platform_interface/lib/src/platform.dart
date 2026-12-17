import 'dart:io';

import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'models.dart';

/// The interface every platform implementation of `wearable_connectivity`
/// extends. Terms follow Apple's WatchConnectivity; Wear OS maps them onto
/// the Wearable Data Layer.
///
/// Contract:
/// - Maps carry JSON values without `null` (bool, num, String, List, Map with
///   String keys); WatchConnectivity rejects `null`. Keys starting with `wc_`
///   or `wo_` are reserved. Wear OS adds the sender's node id as `wc_node` to
///   received messages, replies, application contexts and user info.
/// - All streams exist from construction and do not buffer. Subscribe before
///   [activate]: queued user info and files can arrive right after it.
/// - A call throws if its failure is known while it is awaited. Failures that
///   arrive later are emitted on [errors].
/// - The instance lives as long as the isolate; there is no `dispose`.
///   Only one Flutter engine per process should call [activate]: on iOS the
///   last one to activate receives all events, and an earlier engine's
///   pending [activate] may never complete.
abstract class WearableConnectivityPlatform extends PlatformInterface {
  WearableConnectivityPlatform() : super(token: _token);

  static final Object _token = Object();

  static WearableConnectivityPlatform _instance = _Unimplemented();

  /// The registered implementation. Set by the platform package.
  static WearableConnectivityPlatform get instance => _instance;

  static set instance(WearableConnectivityPlatform instance) {
    PlatformInterface.verify(instance, _token);
    _instance = instance;
  }

  /// Whether this device can talk to a watch at all.
  Future<bool> isSupported() => throw UnimplementedError('isSupported');

  /// Starts the session. Completes when the platform reports it active
  /// (at once if it already is); throws if activation fails or the device is
  /// not supported.
  Future<void> activate() => throw UnimplementedError('activate');

  /// Whether a message sent now can be delivered to the counterpart app.
  ///
  /// watchOS: the watch app is in the foreground. Wear OS: a connected watch
  /// has the app installed (it need not be running).
  Future<bool> isReachable() => throw UnimplementedError('isReachable');

  Stream<bool> get reachabilityChanged =>
      throw UnimplementedError('reachabilityChanged');

  /// Watches the phone is connected to. watchOS returns at most one entry and
  /// needs an activated session ([activate]). Wear OS works without
  /// [activate]; `isAppInstalled` is set while the app is not running, too.
  Future<List<WatchDevice>> devices() => throw UnimplementedError('devices');

  /// Whether [openAppStoreOnWatch] can open the store on the watch: `true` on
  /// Wear OS, `false` on watchOS (there is no API for it). Read it to decide
  /// whether to show an install button. In an app running on a Wear OS watch
  /// it is `true` as well; there the store opens on the phone.
  bool get canOpenAppStoreOnWatch => false;

  /// Opens this app's store page on [device] (from [devices], typically one
  /// with `isAppInstalled == false`), so the user can install the watch app.
  /// Wear OS only, see [canOpenAppStoreOnWatch]; elsewhere throws
  /// [UnsupportedError].
  ///
  /// Completes once the request was sent to the watch, not when the app is
  /// installed: check [devices] again later. Throws [WatchMessageException]
  /// with code `notReachable` (watch not connected), `remoteActivityFailed`
  /// (the watch rejected it), `timeout` (no answer within 10 s; the request
  /// may still have arrived), `unsupported` (no Wear OS Data Layer) or another
  /// Play Services status name.
  Future<void> openAppStoreOnWatch(WatchDevice device) async =>
      throw UnsupportedError('openAppStoreOnWatch is not available here');

  /// Sends [message] to one watch without expecting a reply. Throws
  /// [WatchMessageException] with code `notReachable` if the counterpart is
  /// not reachable; a later delivery error is emitted on [errors].
  ///
  /// [device] (from [devices]) picks the watch; an unknown or unreachable one
  /// throws `notReachable`. Without it, watchOS uses the paired watch and
  /// Wear OS the first reachable node with the app, nearby nodes first.
  Future<void> sendMessage(
    Map<String, dynamic> message, {
    WatchDevice? device,
  }) => throw UnimplementedError('sendMessage');

  /// Sends [message] and completes with the counterpart's reply. Throws
  /// [WatchMessageException] on a send error or after [timeout]. [device] as
  /// in [sendMessage].
  Future<Map<String, dynamic>> sendMessageWithReply(
    Map<String, dynamic> message, {
    Duration timeout = const Duration(seconds: 10),
    WatchDevice? device,
  }) => throw UnimplementedError('sendMessageWithReply');

  Stream<WatchMessage> get messageReceived =>
      throw UnimplementedError('messageReceived');

  /// The application context this side sent last.
  Future<Map<String, dynamic>> applicationContext() =>
      throw UnimplementedError('applicationContext');

  /// The application context received last from the counterpart.
  Future<Map<String, dynamic>> receivedApplicationContext() =>
      throw UnimplementedError('receivedApplicationContext');

  /// Replaces the application context; only the latest one is delivered.
  Future<void> updateApplicationContext(Map<String, dynamic> context) =>
      throw UnimplementedError('updateApplicationContext');

  Stream<Map<String, dynamic>> get applicationContextReceived =>
      throw UnimplementedError('applicationContextReceived');

  /// Queues [userInfo] for one watch, also while the counterpart is not
  /// running. Returns the transfer id.
  ///
  /// [device] picks the watch. watchOS: any device other than the paired
  /// watch throws [WatchMessageException] `notReachable`. Wear OS: the node
  /// must have the app but need not be connected (`devices` lists connected
  /// nodes only; pass an id seen earlier as `WatchDevice(id: …)`); without
  /// [device] a reachable node with the app is used (nearby first), else any
  /// node with the app. Throws `notReachable` if no such node exists.
  Future<String> transferUserInfo(
    Map<String, dynamic> userInfo, {
    WatchDevice? device,
  }) => throw UnimplementedError('transferUserInfo');

  Stream<Map<String, dynamic>> get userInfoReceived =>
      throw UnimplementedError('userInfoReceived');

  /// Sends [file] with [metadata] to one watch. Returns the transfer id used
  /// in [fileTransferEvents]. [device] as in [sendMessage]; watchOS queues
  /// the file for the paired watch. Wear OS: throws [WatchMessageException]
  /// `notReachable` if no node with the app is reachable.
  Future<String> transferFile(
    File file, {
    Map<String, dynamic> metadata = const {},
    WatchDevice? device,
  }) => throw UnimplementedError('transferFile');

  /// Cancels an outgoing file transfer; it ends with
  /// [WatchTransferState.cancelled].
  Future<void> cancelFileTransfer(String id) =>
      throw UnimplementedError('cancelFileTransfer');

  Stream<WatchFileTransferEvent> get fileTransferEvents =>
      throw UnimplementedError('fileTransferEvents');

  Stream<ReceivedWatchFile> get fileReceived =>
      throw UnimplementedError('fileReceived');

  /// Failures that have no awaiting caller.
  Stream<WatchConnectivityError> get errors =>
      throw UnimplementedError('errors');
}

class _Unimplemented extends WearableConnectivityPlatform {}
