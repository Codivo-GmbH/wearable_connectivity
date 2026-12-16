#if os(watchOS)
import Combine
import Foundation
import SwiftProtobuf
import WatchConnectivity
import WatchObjectTransfer

/// The outgoing calls the service makes on its own (confirmations); faked in tests.
protocol SessionProtocol: AnyObject {
    var isReachable: Bool { get }
    func sendMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?, errorHandler: ((Error) -> Void)?)
    func queueUserInfo(_ userInfo: [String: Any])
}

extension WCSession: SessionProtocol {
    func queueUserInfo(_ userInfo: [String: Any]) {
        transferUserInfo(userInfo)
    }
}

/// WatchConnectivity for a native watch app, the counterpart of the Flutter
/// `WearableConnectivity` on the phone.
///
/// The service is the session's only `WCSessionDelegate`. It forwards every callback
/// to `delegate`, except its own confirmations, so hand-written WatchConnectivity
/// code can live next to it; `session` is exposed for the same reason (its
/// `outstandingUserInfoTransfers` also lists confirmations).
///
/// Publishers deliver on the main queue.
public final class WearableConnectivity: NSObject, @unchecked Sendable { // mutable state is main-queue confined
    public static var isSupported: Bool { WCSession.isSupported() }

    public let session: WCSession
    /// Receives every delegate callback before the service handles it.
    ///
    /// A received file is deleted when `session(_:didReceive:)` returns: to keep it,
    /// move it inside the callback. A file the delegate moved (or deleted) counts as
    /// stored and is confirmed to the sender; a file left in place is also
    /// published on `files` / `objects(_:)`.
    public weak var delegate: WCSessionDelegate?

    private let transport: SessionProtocol
    private let fileManager = FileManager.default

    // State below is touched on the main queue only.
    private var pendingActivations: [CheckedContinuation<Void, Error>] = []
    private var progressTimers: [String: Timer] = [:]
    // Cancelled transfers already got their terminal event.
    private var cancelledFileTransfers: Set<String> = []
    // Temp files of `transferObject`, deleted on their terminal event.
    private var objectFiles: [String: URL] = [:]
    private var confirmations = TransferConfirmations()

    private let reachabilitySubject = PassthroughSubject<Bool, Never>()
    private let messageSubject = PassthroughSubject<WatchMessage, Never>()
    private let applicationContextSubject = PassthroughSubject<[String: Any], Never>()
    private let userInfoSubject = PassthroughSubject<[String: Any], Never>()
    private let fileTransferSubject = PassthroughSubject<WatchFileTransferEvent, Never>()
    let fileSubject = PassthroughSubject<ReceivedWatchFile, Never>()
    private let errorSubject = PassthroughSubject<WatchConnectivityError, Never>()

    public convenience override init() {
        self.init(session: .default, transport: WCSession.default)
    }

    init(session: WCSession, transport: SessionProtocol) {
        self.session = session
        self.transport = transport
    }

    // MARK: - Session

    /// Makes the service the session delegate and activates the session.
    public func activate() async throws {
        session.delegate = self
        if session.activationState == .activated { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.main.async {
                // Another call may have completed activation meanwhile.
                if self.session.activationState == .activated { return continuation.resume() }
                self.pendingActivations.append(continuation)
                if self.pendingActivations.count == 1 { self.session.activate() }
            }
        }
    }

    public var isReachable: Bool { session.isReachable }
    public var reachability: AnyPublisher<Bool, Never> { reachabilitySubject.eraseToAnyPublisher() }

    // MARK: - Messages

    /// Sends without waiting for a reply; send errors arrive on `errors`.
    public func sendMessage(_ message: [String: Any]) throws {
        try requireReachable()
        session.sendMessage(message, replyHandler: nil) { [errorSubject] error in
            DispatchQueue.main.async {
                errorSubject.send(WatchConnectivityError(code: "sendFailed", message: error.localizedDescription))
            }
        }
    }

    public func sendMessageWithReply(_ message: [String: Any], timeout: TimeInterval = 10) async throws -> [String: Any] {
        try requireReachable()
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            session.sendMessage(message, replyHandler: { reply in
                once { continuation.resume(returning: reply) }
            }, errorHandler: { error in
                once {
                    continuation.resume(throwing: WatchConnectivityError(code: "sendFailed", message: error.localizedDescription))
                }
            })
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                once { continuation.resume(throwing: WatchConnectivityError(code: "timeout", message: "No reply within \(timeout) s")) }
            }
        }
    }

    public var messages: AnyPublisher<WatchMessage, Never> { messageSubject.eraseToAnyPublisher() }

    // MARK: - Application context

    public var applicationContext: [String: Any] { session.applicationContext }
    public var receivedApplicationContext: [String: Any] { session.receivedApplicationContext }

    public func updateApplicationContext(_ context: [String: Any]) throws {
        try session.updateApplicationContext(context)
    }

    public var applicationContexts: AnyPublisher<[String: Any], Never> { applicationContextSubject.eraseToAnyPublisher() }

    // MARK: - User info

    /// Queues `userInfo` for background delivery; returns the transfer id.
    @discardableResult
    public func transferUserInfo(_ userInfo: [String: Any]) -> String {
        let id = UUID().uuidString
        session.transferUserInfo(userInfo.merging([WatchProtocol.transferIdKey: id]) { $1 })
        return id
    }

    /// Received user info, without the reserved `wc_id`.
    public var userInfos: AnyPublisher<[String: Any], Never> { userInfoSubject.eraseToAnyPublisher() }

    // MARK: - Files

    /// Queues `url` for background delivery; returns the transfer id.
    /// Progress and outcome arrive on `fileTransferEvents`.
    @discardableResult
    public func transferFile(_ url: URL, metadata: [String: Any] = [:]) -> String {
        transferFile(url, metadata: metadata, objectFile: nil)
    }

    public func cancelFileTransfer(_ id: String) throws {
        guard let transfer = session.outstandingFileTransfers.first(where: { $0.id == id }) else {
            throw WatchConnectivityError(code: "notFound", message: "No pending transfer with id \(id)", transferId: id)
        }
        transfer.cancel()
        DispatchQueue.main.async {
            self.stopProgress(id)
            self.cancelledFileTransfers.insert(id)
            self.emit(id, .cancelled, progress: nil)
        }
    }

    public var fileTransferEvents: AnyPublisher<WatchFileTransferEvent, Never> { fileTransferSubject.eraseToAnyPublisher() }

    /// Files sent with `transferFile`; typed objects arrive on `objects(_:)` instead.
    /// Without a subscriber, received files stay in the temporary directory.
    public var files: AnyPublisher<ReceivedWatchFile, Never> {
        fileSubject.filter { $0.metadata[WatchObjectTransfer.typeKey] == nil }.eraseToAnyPublisher()
    }

    public var errors: AnyPublisher<WatchConnectivityError, Never> { errorSubject.eraseToAnyPublisher() }

    // MARK: - Typed objects

    /// Sends a protobuf `object` as a file; returns the transfer id.
    @discardableResult
    public func transferObject<M: Message>(_ object: M) throws -> String {
        let file = try WatchObjectTransfer.write(object)
        return transferFile(file.url, metadata: file.metadata, objectFile: file.url)
    }

    /// Objects of type `M`; other types and plain files are skipped. The received file
    /// is deleted after decoding, so keep one subscription per type. Files that fail
    /// to decode are reported on `errors`.
    public func objects<M: Message>(_ type: M.Type = M.self) -> AnyPublisher<M, Never> {
        fileSubject.compactMap { [weak self] file -> M? in
            guard file.metadata[WatchObjectTransfer.typeKey] as? String == M.protoMessageName else { return nil }
            // Each received file has a folder of its own.
            defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
            do {
                return try WatchObjectTransfer.read(type, from: file.url, metadata: file.metadata)
            } catch {
                self?.errorSubject.send(WatchConnectivityError(code: "objectDecodeFailed", message: error.localizedDescription))
                return nil
            }
        }.eraseToAnyPublisher()
    }

    // MARK: - Received payloads (plain values, called by the delegate methods)

    /// `forward` hands the message to the delegate before subscribers see it;
    /// it is not called for the service's own confirmations.
    func received(message: [String: Any], replyHandler: (([String: Any]) -> Void)?,
                  forward: (WatchMessage) -> Void = { _ in }) {
        if let id = WatchProtocol.ackId(of: message) { return confirm(id) }
        let received = WatchMessage(data: message, replyHandler: replyHandler)
        forward(received)
        DispatchQueue.main.async { self.messageSubject.send(received) }
    }

    func received(userInfo: [String: Any]) {
        if let id = WatchProtocol.ackId(of: userInfo) { return confirm(id) }
        let stripped = WatchProtocol.strippingTransferId(userInfo)
        DispatchQueue.main.async { self.userInfoSubject.send(stripped) }
    }

    /// Call after the delegate saw the file and before the system deletes it.
    func received(fileURL: URL, metadata: [String: Any]) {
        let id = metadata[WatchProtocol.transferIdKey] as? String
        if fileManager.fileExists(atPath: fileURL.path) {
            let directory = fileManager.temporaryDirectory
                .appendingPathComponent("wearable_connectivity", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            do {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                let destination = directory.appendingPathComponent(fileURL.lastPathComponent)
                try fileManager.moveItem(at: fileURL, to: destination)
                let file = ReceivedWatchFile(url: destination, metadata: WatchProtocol.strippingTransferId(metadata))
                DispatchQueue.main.async { self.fileSubject.send(file) }
            } catch {
                try? fileManager.removeItem(at: directory)
                let failure = WatchConnectivityError(code: "fileStoreFailed", message: error.localizedDescription, transferId: id)
                DispatchQueue.main.async { self.errorSubject.send(failure) }
                return
            }
        }
        // Stored here, or taken by the delegate.
        if let id { sendAck(id) }
    }

    func finished(fileTransferId id: String?, progress: Double?, error: Error?) {
        guard let id else { return }
        DispatchQueue.main.async {
            self.stopProgress(id)
            if self.cancelledFileTransfers.remove(id) != nil { return }
            self.emit(id, error == nil ? .completed : .failed, progress: progress, error: error?.localizedDescription)
        }
    }

    // MARK: - Helpers

    private func requireReachable() throws {
        guard session.isReachable else {
            throw WatchConnectivityError(code: "notReachable", message: "The phone app is not reachable")
        }
    }

    private func transferFile(_ url: URL, metadata: [String: Any], objectFile: URL?) -> String {
        let id = UUID().uuidString
        let transfer = session.transferFile(url, metadata: metadata.merging([WatchProtocol.transferIdKey: id]) { $1 })
        DispatchQueue.main.async {
            self.confirmations.register(id)
            self.objectFiles[id] = objectFile
            self.observeProgress(of: transfer, id: id)
        }
        return id
    }

    /// D1: a message when reachable (fast), else or on failure user info (queued).
    private func sendAck(_ id: String) {
        let ack = WatchProtocol.ack(id)
        guard transport.isReachable else { return transport.queueUserInfo(ack) }
        transport.sendMessage(ack, replyHandler: nil) { [transport] _ in transport.queueUserInfo(ack) }
    }

    private func confirm(_ id: String) {
        DispatchQueue.main.async {
            guard self.confirmations.confirm(id) else { return }
            self.fileTransferSubject.send(WatchFileTransferEvent(id: id, state: .completed, progress: 1, error: nil, confirmed: true))
        }
    }

    /// Main queue only.
    private func emit(_ id: String, _ state: WatchTransferState, progress: Double?, error: String? = nil) {
        let confirmed = confirmations.confirmed(after: state, id: id)
        fileTransferSubject.send(WatchFileTransferEvent(id: id, state: state, progress: progress, error: error, confirmed: confirmed))
        if state != .inProgress, let url = objectFiles.removeValue(forKey: id) {
            try? fileManager.removeItem(at: url)
        }
    }

    private func observeProgress(of transfer: WCSessionFileTransfer, id: String) {
        stopProgress(id)
        // A deliberate throttle: KVO on `fractionCompleted` would fire far more often.
        var lastCompleted: Int64 = -1
        progressTimers[id] = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            let progress = transfer.progress
            if progress.isFinished || progress.isCancelled {
                timer.invalidate()
                return
            }
            guard progress.completedUnitCount != lastCompleted else { return }
            lastCompleted = progress.completedUnitCount
            self?.emit(id, .inProgress, progress: progress.fraction)
        }
    }

    private func stopProgress(_ id: String) {
        progressTimers.removeValue(forKey: id)?.invalidate()
    }
}

// MARK: - WCSessionDelegate

extension WearableConnectivity: WCSessionDelegate {
    public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        delegate?.session(session, activationDidCompleteWith: activationState, error: error)
        let isReachable = session.isReachable
        DispatchQueue.main.async {
            let continuations = self.pendingActivations
            self.pendingActivations = []
            continuations.forEach { continuation in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
            self.reachabilitySubject.send(isReachable)
        }
    }

    public func sessionReachabilityDidChange(_ session: WCSession) {
        delegate?.sessionReachabilityDidChange?(session)
        let isReachable = session.isReachable
        DispatchQueue.main.async { self.reachabilitySubject.send(isReachable) }
    }

    public func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        delegate?.sessionCompanionAppInstalledDidChange?(session)
    }

    public func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        received(message: message, replyHandler: nil) { _ in
            delegate?.session?(session, didReceiveMessage: message)
        }
    }

    public func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        // The delegate and subscribers share one reply; the first call wins.
        received(message: message, replyHandler: replyHandler) { received in
            delegate?.session?(session, didReceiveMessage: message) { _ = received.reply?($0) }
        }
    }

    public func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        delegate?.session?(session, didReceiveMessageData: messageData)
    }

    public func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        delegate?.session?(session, didReceiveMessageData: messageData, replyHandler: replyHandler)
    }

    public func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        delegate?.session?(session, didReceiveApplicationContext: applicationContext)
        DispatchQueue.main.async { self.applicationContextSubject.send(applicationContext) }
    }

    public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if !WatchProtocol.isInternal(userInfo) { delegate?.session?(session, didReceiveUserInfo: userInfo) }
        received(userInfo: userInfo)
    }

    public func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        guard !WatchProtocol.isInternal(userInfoTransfer.userInfo) else { return }
        delegate?.session?(session, didFinish: userInfoTransfer, error: error)
        guard let error else { return }
        let failure = WatchConnectivityError(code: "userInfoTransferFailed", message: error.localizedDescription,
                                             transferId: userInfoTransfer.userInfo[WatchProtocol.transferIdKey] as? String)
        DispatchQueue.main.async { self.errorSubject.send(failure) }
    }

    public func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The system deletes the file when this returns: the delegate goes first, then
        // the service moves what is left.
        delegate?.session?(session, didReceive: file)
        received(fileURL: file.fileURL, metadata: file.metadata ?? [:])
    }

    public func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        delegate?.session?(session, didFinish: fileTransfer, error: error)
        finished(fileTransferId: fileTransfer.id, progress: fileTransfer.progress.fraction, error: error)
    }
}

private extension WCSessionFileTransfer {
    var id: String? { file.metadata?[WatchProtocol.transferIdKey] as? String }
}

private extension Progress {
    /// 0...1, `nil` while the total is unknown.
    var fraction: Double? {
        totalUnitCount > 0 ? fractionCompleted : nil
    }
}
#endif
