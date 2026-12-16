/// Reserved keys of the free payloads. The Swift plugin and
/// `WearableConnectivityKit` use the same keys; a test checks it.
library;

/// The transfer id in file metadata and user info.
const transferIdKey = 'wc_id';

/// The id of a stored file in the receiver's confirmation (message or user info).
const ackKey = 'wc_ack';
