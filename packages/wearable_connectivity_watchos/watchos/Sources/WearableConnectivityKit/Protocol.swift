import Foundation

/// Reserved payload keys, shared with the Flutter plugin (`protocol.dart`).
public enum WatchProtocol {
    /// The transfer id in file metadata and user info.
    public static let transferIdKey = "wc_id"
    /// The id of a stored file in the receiver's confirmation (message or user info).
    public static let ackKey = "wc_ack"

    static func ack(_ id: String) -> [String: Any] { [ackKey: id] }

    static func ackId(of payload: [String: Any]) -> String? { payload[ackKey] as? String }

    /// Confirmations are the service's own traffic and never reach the app.
    static func isInternal(_ payload: [String: Any]) -> Bool { ackId(of: payload) != nil }

    static func strippingTransferId(_ payload: [String: Any]) -> [String: Any] {
        payload.filter { $0.key != transferIdKey }
    }
}

public enum WatchTransferState: Equatable {
    case inProgress, completed, failed, cancelled
}

/// Progress and outcome of an outgoing file transfer.
///
/// Every transfer ends with one terminal event. A confirmation that arrives after
/// `completed` is one more event (`completed`, `confirmed: true`), so a transfer can
/// have two terminal events. "Not confirmed yet" and "never" look the same:
/// receivers without this service or the Flutter plugin never confirm.
public struct WatchFileTransferEvent: Equatable {
    public let id: String
    public let state: WatchTransferState
    /// 0...1, `nil` while unknown.
    public let progress: Double?
    public let error: String?
    /// The receiving app stored the file.
    public let confirmed: Bool

    public var isTerminal: Bool { state != .inProgress }
}

public struct WatchConnectivityError: Error {
    public let code: String
    public let message: String
    public let transferId: String?

    public init(code: String, message: String, transferId: String? = nil) {
        self.code = code
        self.message = message
        self.transferId = transferId
    }
}

/// A file received from the counterpart, moved out of WatchConnectivity's reach.
/// The caller owns it and deletes it when done.
public struct ReceivedWatchFile {
    public let url: URL
    /// Without the reserved `wc_id`.
    public let metadata: [String: Any]
}

/// A message received from the counterpart.
public struct WatchMessage {
    public let data: [String: Any]
    /// Set only if the sender waits for a reply. Answer every such message, else
    /// the sender times out. Shared with the app delegate's `replyHandler`: the first
    /// call is delivered, later calls return `false`. Callable from any thread.
    public let reply: (([String: Any]) -> Bool)?

    public var expectsReply: Bool { reply != nil }
}

/// Runs a body at most once, from any thread.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    @discardableResult
    func callAsFunction(_ body: () -> Void) -> Bool {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { body() }
        return first
    }
}

extension WatchMessage {
    /// Wraps WatchConnectivity's `replyHandler`, which may be called only once.
    init(data: [String: Any], replyHandler: (([String: Any]) -> Void)?) {
        self.data = data
        reply = replyHandler.map { handler in
            let once = Once()
            return { reply in once { handler(reply) } }
        }
    }
}

/// Matches confirmations to outgoing file transfers; the receiver's ack can arrive
/// before, during or after WatchConnectivity reports the transfer finished.
struct TransferConfirmations {
    private enum Entry { case open, confirmed, completed }

    // shortcut: ids of completed but unconfirmed transfers are kept for the process
    // lifetime (unbounded), cap them if that ever matters.
    private var entries: [String: Entry] = [:]

    /// Call when the transfer starts; only registered ids are confirmed.
    mutating func register(_ id: String) {
        entries[id] = .open
    }

    /// Whether the event for `state` carries `confirmed`.
    mutating func confirmed(after state: WatchTransferState, id: String) -> Bool {
        guard let entry = entries[id] else { return false }
        switch state {
        case .inProgress:
            return false
        case .completed:
            entries[id] = entry == .confirmed ? nil : .completed
            return entry == .confirmed
        case .failed, .cancelled:
            entries[id] = nil
            return false
        }
    }

    /// Records the receiver's ack. Returns `true` if the transfer already completed,
    /// so one extra `completed, confirmed` event is due.
    mutating func confirm(_ id: String) -> Bool {
        switch entries[id] {
        case .open:
            entries[id] = .confirmed
            return false
        case .completed:
            entries[id] = nil
            return true
        case .confirmed, nil:
            return false
        }
    }
}
