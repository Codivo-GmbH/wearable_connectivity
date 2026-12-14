import 'dart:io';

/// `WCSessionActivationState`.
enum WatchActivationState { notActivated, inactive, activated }

/// The Apple Watch paired with this iPhone. Valid only while the session is
/// activated.
class PairedWatch {
  const PairedWatch({
    required this.isPaired,
    required this.isWatchAppInstalled,
    required this.isComplicationEnabled,
  });

  final bool isPaired;
  final bool isWatchAppInstalled;

  /// Whether the app's complication is on the active watch face; complication
  /// user info transfers fail otherwise.
  final bool isComplicationEnabled;

  @override
  String toString() =>
      'PairedWatch(isPaired: $isPaired, isWatchAppInstalled: $isWatchAppInstalled, isComplicationEnabled: $isComplicationEnabled)';
}

/// An outgoing user info transfer (`WCSessionUserInfoTransfer`).
class WatchUserInfoTransfer {
  const WatchUserInfoTransfer({
    required this.id,
    required this.userInfo,
    required this.isComplication,
    required this.isTransferring,
    this.error,
  });

  /// The id returned by `transferUserInfo`.
  final String id;
  final Map<String, dynamic> userInfo;
  final bool isComplication;
  final bool isTransferring;

  /// Set on `userInfoTransferFinished` if the transfer failed.
  final String? error;

  @override
  String toString() =>
      'WatchUserInfoTransfer(id: $id, isComplication: $isComplication, isTransferring: $isTransferring, error: $error, userInfo: $userInfo)';
}

/// An outgoing file transfer that has not finished yet
/// (`WCSessionFileTransfer`).
class WatchFileTransfer {
  const WatchFileTransfer({
    required this.id,
    required this.file,
    required this.metadata,
    required this.isTransferring,
    this.progress,
  });

  /// The id returned by `transferFile`.
  final String id;
  final File file;
  final Map<String, dynamic> metadata;
  final bool isTransferring;

  /// Fraction 0..1, or `null` if not known yet.
  final double? progress;

  @override
  String toString() =>
      'WatchFileTransfer(id: $id, file: ${file.path}, isTransferring: $isTransferring, progress: $progress, metadata: $metadata)';
}
