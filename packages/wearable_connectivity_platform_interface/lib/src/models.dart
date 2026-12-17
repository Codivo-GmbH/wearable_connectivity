import 'dart:io';

/// A watch the phone can talk to.
class WatchDevice {
  const WatchDevice({required this.id, this.name, this.isAppInstalled});

  /// Platform id. Wear OS: node id. watchOS: always `"paired"`, because
  /// WatchConnectivity exposes neither an id nor a name.
  final String id;

  /// Display name, if the platform knows it.
  final String? name;

  /// Whether the counterpart app is installed, if the platform knows it.
  /// Wear OS: the node advertises the capability `wearable_connectivity`.
  final bool? isAppInstalled;

  @override
  String toString() =>
      'WatchDevice(id: $id, name: $name, isAppInstalled: $isAppInstalled)';
}

/// Answers a received message. Can be called once.
typedef WatchReply = Future<void> Function(Map<String, dynamic> reply);

/// A message received from the counterpart app.
class WatchMessage {
  WatchMessage({required this.data, this.reply});

  final Map<String, dynamic> data;

  /// Set only if the sender waits for a reply (`sendMessageWithReply`).
  /// Answer every such message: the sender waits until its own timeout, and
  /// on iOS an unanswered reply expires after 60 seconds. Throws
  /// [WatchMessageException] if the reply cannot be delivered.
  final WatchReply? reply;

  bool get expectsReply => reply != null;

  @override
  String toString() => 'WatchMessage(data: $data, expectsReply: $expectsReply)';
}

enum WatchTransferState { inProgress, completed, failed, cancelled }

/// Progress and outcome of an outgoing file transfer.
///
/// Every transfer ends with one terminal event ([WatchTransferState.completed],
/// [WatchTransferState.failed] or [WatchTransferState.cancelled]). On watchOS
/// the confirmation can arrive later as one more event (`completed`,
/// [confirmed] `true`), so `where((e) => e.isTerminal)` can see two events for
/// one id. "Not confirmed yet" and "never confirmed" look the same: receivers
/// without this library (e.g. a raw `WCSession`) never confirm.
class WatchFileTransferEvent {
  const WatchFileTransferEvent({
    required this.id,
    required this.state,
    this.progress,
    this.error,
    this.confirmed = false,
  });

  /// The id returned by `transferFile`.
  final String id;
  final WatchTransferState state;

  /// Fraction 0..1, or `null` if the platform does not know it yet.
  final double? progress;

  /// Set when [state] is [WatchTransferState.failed].
  final String? error;

  /// The receiving app stored the file natively; its app code may not have
  /// seen it yet. Always `true` with `completed` on Wear OS.
  final bool confirmed;

  bool get isTerminal => state != WatchTransferState.inProgress;

  @override
  String toString() =>
      'WatchFileTransferEvent(id: $id, state: ${state.name}, progress: $progress, error: $error, confirmed: $confirmed)';
}

/// A file received from the counterpart app.
///
/// The caller owns [file]: move or delete it.
class ReceivedWatchFile {
  const ReceivedWatchFile({required this.file, this.metadata = const {}});

  final File file;
  final Map<String, dynamic> metadata;

  @override
  String toString() =>
      'ReceivedWatchFile(file: ${file.path}, metadata: $metadata)';
}

/// Thrown by `sendMessageWithReply` (and `sendMessage`) when a message cannot
/// be delivered or no reply arrives in time, and by `openAppStoreOnWatch`.
class WatchMessageException implements Exception {
  const WatchMessageException(this.code, this.message);

  /// `notReachable`, `timeout` or a platform error code.
  final String code;
  final String message;

  @override
  String toString() => 'WatchMessageException($code): $message';
}

/// A failure that arrives after the call that caused it has completed,
/// e.g. a late send error of `sendMessage` or a failed user info transfer.
class WatchConnectivityError {
  const WatchConnectivityError({
    required this.code,
    required this.message,
    this.transferId,
  });

  final String code;
  final String message;

  /// The transfer this error belongs to, if any.
  final String? transferId;

  @override
  String toString() =>
      'WatchConnectivityError($code${transferId == null ? '' : ', transfer $transferId'}): $message';
}
