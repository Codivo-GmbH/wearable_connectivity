// The contract between the Dart and the Swift side of this plugin.
//
// Regenerate both sides after a change, from this package's directory:
//   dart run pigeon --input pigeons/messages.dart
// Free payloads (message, reply, context, user info, metadata) stay maps.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'wearable_connectivity_watchos',
    dartOut: 'lib/src/messages.g.dart',
    // One literal: Pigeon does not evaluate adjacent strings here.
    swiftOut:
        'ios/wearable_connectivity_watchos/Sources/wearable_connectivity_watchos/Messages.g.swift',
  ),
)
class PairedWatchMessage {
  PairedWatchMessage(
    this.isPaired,
    this.isWatchAppInstalled,
    this.isComplicationEnabled,
  );
  bool isPaired;
  bool isWatchAppInstalled;
  bool isComplicationEnabled;
}

/// The transfer id is the `wc_id` entry of [userInfo].
class UserInfoTransferMessage {
  UserInfoTransferMessage(
    this.userInfo,
    this.isComplication,
    this.isTransferring,
    this.error,
  );
  Map<String, Object?> userInfo;
  bool isComplication;
  bool isTransferring;
  String? error;
}

/// The transfer id is the `wc_id` entry of [metadata].
class FileTransferMessage {
  FileTransferMessage(
    this.path,
    this.metadata,
    this.isTransferring,
    this.progress,
  );
  String path;
  Map<String, Object?> metadata;
  bool isTransferring;
  double? progress;
}

/// Same names as `WatchTransferState`.
enum TransferStateMessage { inProgress, completed, failed, cancelled }

/// Dart → native.
@HostApi()
abstract class WatchHostApi {
  bool isSupported();
  @asyncCallback
  void activate();

  /// `WCSessionActivationState.rawValue` = `WatchActivationState.index`.
  int activationState();
  bool isReachable();
  PairedWatchMessage pairedWatch();

  /// A reply is requested only if [replyId] is set; it arrives as
  /// `messageReply` or `messageError` with that id.
  void sendMessage(Map<String, Object?> message, String? replyId);
  void replyMessage(String replyId, Map<String, Object?> reply);
  Map<String, Object?> applicationContext();
  Map<String, Object?> receivedApplicationContext();
  void updateApplicationContext(Map<String, Object?> context);
  void transferUserInfo(Map<String, Object?> userInfo, bool complication);
  int remainingComplicationUserInfoTransfers();
  List<UserInfoTransferMessage> pendingUserInfoTransfers();
  void cancelUserInfoTransfer(String id);
  void transferFile(String path, Map<String, Object?> metadata);
  void cancelFileTransfer(String id);
  List<FileTransferMessage> pendingFileTransfers();
}

/// Native → Dart. Callback style keeps the events in order: Swift sends them
/// one after another from the main queue.
@FlutterApi()
abstract class WatchEventsApi {
  @asyncCallback
  void activationStateChanged(int state);
  @asyncCallback
  void reachabilityChanged(bool isReachable);
  @asyncCallback
  void pairedWatchChanged(PairedWatchMessage watch);
  @asyncCallback
  void messageReceived(Map<String, Object?> message, String? replyId);
  @asyncCallback
  void messageReply(String replyId, Map<String, Object?> reply);
  @asyncCallback
  void messageError(String code, String message, String? replyId);
  @asyncCallback
  void applicationContextReceived(Map<String, Object?> context);
  @asyncCallback
  void userInfoReceived(Map<String, Object?> userInfo);
  @asyncCallback
  void userInfoTransferFinished(UserInfoTransferMessage transfer);
  @asyncCallback
  void pendingUserInfoTransfersChanged(List<UserInfoTransferMessage> transfers);
  @asyncCallback
  void fileTransfer(
    String id,
    TransferStateMessage state,
    double? progress,
    String? error,
  );

  /// The receiving app stored the file of transfer [id] (its `wc_ack`).
  @asyncCallback
  void fileTransferConfirmed(String id);
  @asyncCallback
  void pendingFileTransfersChanged(List<FileTransferMessage> transfers);
  @asyncCallback
  void fileReceived(String path, Map<String, Object?> metadata);
  @asyncCallback
  void error(String code, String message, String? transferId);
}
