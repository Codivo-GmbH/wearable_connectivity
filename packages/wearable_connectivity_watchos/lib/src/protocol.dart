/// Names shared with the Swift plugin
/// (`ios/wearable_connectivity_watchos/Sources/…/WearableConnectivityWatchOSPlugin.swift`).
/// A test checks every name against it; the wire name is the enum's `name`.
library;

const methodChannelName = 'wearable_connectivity_watchos';
const eventChannelName = 'wearable_connectivity_watchos/events';

/// Dart → native.
enum Method {
  isSupported,
  activate,
  activationState,
  isReachable,
  pairedWatch,
  sendMessage,
  replyMessage,
  applicationContext,
  receivedApplicationContext,
  updateApplicationContext,
  transferUserInfo,
  remainingComplicationUserInfoTransfers,
  pendingUserInfoTransfers,
  cancelUserInfoTransfer,
  transferFile,
  cancelFileTransfer,
  pendingFileTransfers,
}

/// Native → Dart.
enum Event {
  activationStateChanged,
  reachabilityChanged,
  pairedWatchChanged,
  messageReceived,
  messageReply,
  messageError,
  applicationContextReceived,
  userInfoReceived,
  userInfoTransferFinished,
  pendingUserInfoTransfersChanged,
  fileTransfer,
  pendingFileTransfersChanged,
  fileReceived,
  error,
}

/// Reserved key carrying the transfer id in file metadata and user info.
const transferIdKey = 'wc_id';
