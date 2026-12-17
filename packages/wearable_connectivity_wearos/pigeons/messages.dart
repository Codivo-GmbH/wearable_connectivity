// The contract between the Dart side and the Kotlin plugin adapter.
//
// Regenerate both sides after a change, from this package's directory:
//   dart run pigeon --input pigeons/messages.dart
// Free payloads (message, reply, context, user info, metadata, data items)
// stay maps of JSON values.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'wearable_connectivity_wearos',
    dartOut: 'lib/src/messages.g.dart',
    // One literal: Pigeon does not evaluate adjacent strings here.
    kotlinOut:
        'android/src/main/kotlin/de/codivo/wearable_connectivity_wearos/Messages.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'de.codivo.wearable_connectivity_wearos',
    ),
  ),
)
class WearNodeMessage {
  WearNodeMessage(
    this.id,
    this.displayName,
    this.isNearby,
    this.isAppInstalled,
  );
  String id;
  String displayName;
  bool isNearby;

  /// Set by `devices` only.
  bool? isAppInstalled;
}

class WearDataItemMessage {
  WearDataItemMessage(this.nodeId, this.path, this.data);
  String nodeId;
  String path;
  Map<String, Object?> data;
}

/// `Download/<relativePath>/<fileName>` on the receiver.
class WearFileStorageMessage {
  WearFileStorageMessage(this.relativePath, this.fileName);
  String relativePath;
  String fileName;
}

/// Same names as `WatchTransferState`.
enum TransferStateMessage { inProgress, completed, failed, cancelled }

/// Dart → Kotlin. Errors: `PlatformException` with code `notReachable`,
/// `timeout`, `remoteActivityFailed`, `invalidArgument`, `invalidState` or a
/// Play Services status name.
@HostApi()
abstract class WearHostApi {
  @async
  bool isSupported();
  @async
  void activate();
  @async
  bool isReachable();
  @async
  List<WearNodeMessage> devices();

  /// [nodeId] null: the core picks the node.
  @async
  void sendMessage(Map<String, Object?> message, String? nodeId);
  @async
  Map<String, Object?> sendMessageWithReply(
    Map<String, Object?> message,
    int timeoutMs,
    String? nodeId,
  );

  /// Answers the message delivered with [replyId] in `messageReceived`.
  @async
  void replyMessage(String replyId, Map<String, Object?> reply);
  @async
  Map<String, Object?> applicationContext();
  @async
  Map<String, Object?> receivedApplicationContext();
  @async
  void updateApplicationContext(Map<String, Object?> context);

  /// Returns the transfer id.
  @async
  String transferUserInfo(Map<String, Object?> userInfo, String? nodeId);

  /// Returns the transfer id.
  @async
  String transferFile(
    String path,
    Map<String, Object?> metadata,
    WearFileStorageMessage? storage,
    String? nodeId,
  );
  @async
  void cancelFileTransfer(String id);
  @async
  List<WearNodeMessage> connectedNodes();
  @async
  WearNodeMessage localNode();
  @async
  void addLocalCapability(String name);
  @async
  void removeLocalCapability(String name);
  @async
  List<WearNodeMessage> capableNodes(String name);
  @async
  void watchCapability(String name);
  @async
  void putDataItem(String path, Map<String, Object?> data);
  @async
  List<WearDataItemMessage> dataItems(String path);
  @async
  int deleteDataItems(String path);
  @async
  void setReceiveDirectory(String path);

  /// Opens [uri] on the node [nodeId]. Errors: `notReachable`, `timeout`,
  /// `remoteActivityFailed` or a Play Services status name.
  @async
  void startRemoteActivity(String nodeId, String uri);

  /// Opens this app's store page on the node [nodeId], like
  /// [startRemoteActivity].
  @async
  void openAppStoreOnWatch(String nodeId);
}

/// Kotlin → Dart, sent one after another on the main thread.
@FlutterApi()
abstract class WearEventsApi {
  @asyncCallback
  void reachabilityChanged(bool isReachable);

  /// [replyId] is set if the sender waits for a reply (`replyMessage`).
  @asyncCallback
  void messageReceived(Map<String, Object?> message, String? replyId);
  @asyncCallback
  void applicationContextReceived(Map<String, Object?> context);
  @asyncCallback
  void userInfoReceived(Map<String, Object?> userInfo);
  @asyncCallback
  void fileTransfer(
    String id,
    TransferStateMessage state,
    double? progress,
    String? error,
  );
  @asyncCallback
  void fileReceived(String path, Map<String, Object?> metadata);
  @asyncCallback
  void storedFileReceived(String uri, Map<String, Object?> metadata);
  @asyncCallback
  void capabilityChanged(String name, List<WearNodeMessage> nodes);
  @asyncCallback
  void dataChanged(
    String nodeId,
    String path,
    Map<String, Object?>? data,
    bool deleted,
  );
  @asyncCallback
  void error(String code, String message, String? transferId);
}
