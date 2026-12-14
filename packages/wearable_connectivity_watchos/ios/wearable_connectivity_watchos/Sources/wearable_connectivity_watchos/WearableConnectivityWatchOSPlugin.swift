import Flutter
import UIKit
import WatchConnectivity

/// Reserved key carrying the transfer id in file metadata and user info.
private let transferIdKey = "wc_id"

/// WatchConnectivity for `wearable_connectivity`. Method and event names are
/// listed in `lib/src/protocol.dart`; a Dart test checks that they appear here.
///
/// Everything that touches state runs on the main queue: Flutter calls
/// `handle` there, and every `WCSessionDelegate` callback hops to it.
public class WearableConnectivityWatchOSPlugin: NSObject, FlutterPlugin {
    private let events: FlutterMethodChannel
    private var pendingActivations: [FlutterResult] = []
    private var replyHandlers: [String: ([String: Any]) -> Void] = [:]
    private var progressTimers: [String: Timer] = [:]
    // Cancelled transfers already got their terminal event.
    private var cancelledFileTransfers: Set<String> = []

    public static func register(with registrar: FlutterPluginRegistrar) {
        let instance = WearableConnectivityWatchOSPlugin(
            events: FlutterMethodChannel(name: "wearable_connectivity_watchos/events", binaryMessenger: registrar.messenger()))
        registrar.addMethodCallDelegate(
            instance,
            channel: FlutterMethodChannel(name: "wearable_connectivity_watchos", binaryMessenger: registrar.messenger()))
    }

    init(events: FlutterMethodChannel) {
        self.events = events
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        if call.method == "isSupported" {
            result(WCSession.isSupported())
            return
        }
        guard WCSession.isSupported() else {
            result(FlutterError(code: "unsupported", message: "WatchConnectivity is not supported on this device", details: nil))
            return
        }
        let session = WCSession.default
        let args = call.arguments as? [String: Any] ?? [:]

        switch call.method {
        case "activate":
            // The last engine that activates owns the session delegate.
            session.delegate = self
            if session.activationState == .activated {
                result(nil)
                return
            }
            pendingActivations.append(result)
            if pendingActivations.count == 1 {
                session.activate()
            }
        case "activationState":
            result(session.activationState.rawValue)
        case "isReachable":
            result(session.isReachable)
        case "pairedWatch":
            result(session.pairedWatch)
        case "sendMessage":
            guard let message = args["message"] as? [String: Any] else { return badArguments(call, result) }
            guard session.isReachable else {
                result(FlutterError(code: "notReachable", message: "The watch app is not reachable", details: nil))
                return
            }
            let replyId = args["replyId"] as? String
            let replyHandler: (([String: Any]) -> Void)? = replyId.map { id in
                { reply in self.emit("messageReply", ["replyId": id, "reply": reply]) }
            }
            session.sendMessage(message, replyHandler: replyHandler) { error in
                var event: [String: Any] = ["code": "sendFailed", "message": error.localizedDescription]
                event["replyId"] = replyId
                self.emit("messageError", event)
            }
            result(nil)
        case "replyMessage":
            guard let id = args["replyId"] as? String, let reply = args["reply"] as? [String: Any] else {
                return badArguments(call, result)
            }
            guard let handler = replyHandlers.removeValue(forKey: id) else {
                result(FlutterError(code: "replyExpired", message: "No received message waits for reply \(id)", details: nil))
                return
            }
            handler(reply)
            result(nil)
        case "applicationContext":
            result(session.applicationContext)
        case "receivedApplicationContext":
            result(session.receivedApplicationContext)
        case "updateApplicationContext":
            guard let context = args["context"] as? [String: Any] else { return badArguments(call, result) }
            do {
                try session.updateApplicationContext(context)
                result(nil)
            } catch {
                result(FlutterError(code: "updateFailed", message: error.localizedDescription, details: nil))
            }
        case "transferUserInfo":
            guard let userInfo = args["userInfo"] as? [String: Any] else { return badArguments(call, result) }
            if args["complication"] as? Bool == true {
                session.transferCurrentComplicationUserInfo(userInfo)
            } else {
                session.transferUserInfo(userInfo)
            }
            result(nil)
            emitPendingUserInfoTransfers(session)
        case "remainingComplicationUserInfoTransfers":
            result(session.remainingComplicationUserInfoTransfers)
        case "pendingUserInfoTransfers":
            result(session.outstandingUserInfoTransfers.map(\.dictionary))
        case "cancelUserInfoTransfer":
            guard let id = args["id"] as? String else { return badArguments(call, result) }
            guard let transfer = session.outstandingUserInfoTransfers.first(where: { $0.id == id }) else {
                return notFound(id, result)
            }
            transfer.cancel()
            result(nil)
            emitPendingUserInfoTransfers(session)
        case "transferFile":
            guard let path = args["path"] as? String, let metadata = args["metadata"] as? [String: Any],
                  let id = metadata[transferIdKey] as? String else {
                return badArguments(call, result)
            }
            let transfer = session.transferFile(URL(fileURLWithPath: path), metadata: metadata)
            observeProgress(of: transfer, id: id)
            result(nil)
            emitPendingFileTransfers(session)
        case "cancelFileTransfer":
            guard let id = args["id"] as? String else { return badArguments(call, result) }
            guard let transfer = session.outstandingFileTransfers.first(where: { $0.id == id }) else {
                return notFound(id, result)
            }
            transfer.cancel()
            stopProgress(id)
            cancelledFileTransfers.insert(id)
            emit("fileTransfer", ["id": id, "state": "cancelled"])
            result(nil)
            emitPendingFileTransfers(session)
        case "pendingFileTransfers":
            result(session.outstandingFileTransfers.map(\.dictionary))
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - Helpers

    private func emit(_ event: String, _ arguments: Any?) {
        DispatchQueue.main.async {
            self.events.invokeMethod(event, arguments: arguments)
        }
    }

    private func emitPendingUserInfoTransfers(_ session: WCSession) {
        emit("pendingUserInfoTransfersChanged", session.outstandingUserInfoTransfers.map(\.dictionary))
    }

    private func emitPendingFileTransfers(_ session: WCSession) {
        emit("pendingFileTransfersChanged", session.outstandingFileTransfers.map(\.dictionary))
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
            var event: [String: Any] = ["id": id, "state": "inProgress"]
            event["progress"] = progress.fraction
            self?.emit("fileTransfer", event)
        }
    }

    private func stopProgress(_ id: String) {
        progressTimers.removeValue(forKey: id)?.invalidate()
    }

    private func badArguments(_ call: FlutterMethodCall, _ result: FlutterResult) {
        result(FlutterError(code: "badArguments", message: "Invalid arguments for \(call.method)", details: nil))
    }

    private func notFound(_ id: String, _ result: FlutterResult) {
        result(FlutterError(code: "notFound", message: "No pending transfer with id \(id)", details: nil))
    }
}

// MARK: - WCSessionDelegate

extension WearableConnectivityWatchOSPlugin: WCSessionDelegate {
    public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            let results = self.pendingActivations
            self.pendingActivations = []
            let reply = error.map { FlutterError(code: "activationFailed", message: $0.localizedDescription, details: nil) }
            results.forEach { $0(reply) }
            self.emit("activationStateChanged", activationState.rawValue)
            self.emit("reachabilityChanged", session.isReachable)
            self.emit("pairedWatchChanged", session.pairedWatch)
        }
    }

    public func sessionDidBecomeInactive(_ session: WCSession) {
        emit("activationStateChanged", session.activationState.rawValue)
    }

    public func sessionDidDeactivate(_ session: WCSession) {
        emit("activationStateChanged", session.activationState.rawValue)
        // The user switched watches: Apple asks to activate again for the new one.
        session.activate()
    }

    public func sessionReachabilityDidChange(_ session: WCSession) {
        emit("reachabilityChanged", session.isReachable)
    }

    public func sessionWatchStateDidChange(_ session: WCSession) {
        emit("pairedWatchChanged", session.pairedWatch)
    }

    public func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        emit("messageReceived", ["message": message])
    }

    public func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let replyId = UUID().uuidString
        DispatchQueue.main.async {
            self.replyHandlers[replyId] = replyHandler
            self.events.invokeMethod("messageReceived", arguments: ["message": message, "replyId": replyId])
        }
        // Unanswered messages would keep their handler forever; the watch has given up by then.
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            self.replyHandlers.removeValue(forKey: replyId)
        }
    }

    public func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        emit("applicationContextReceived", applicationContext)
    }

    public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        emit("userInfoReceived", userInfo)
    }

    public func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        var event = userInfoTransfer.dictionary
        event["error"] = error?.localizedDescription
        emit("userInfoTransferFinished", event)
        // The session still lists the finished transfer until this callback returns.
        emit("pendingUserInfoTransfersChanged",
             session.outstandingUserInfoTransfers.filter { $0 !== userInfoTransfer }.map(\.dictionary))
    }

    public func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        DispatchQueue.main.async {
            if let id = fileTransfer.id {
                self.stopProgress(id)
                if self.cancelledFileTransfers.remove(id) == nil {
                    var event: [String: Any] = ["id": id, "state": error == nil ? "completed" : "failed"]
                    event["progress"] = fileTransfer.progress.fraction
                    event["error"] = error?.localizedDescription
                    self.events.invokeMethod("fileTransfer", arguments: event)
                }
            }
            // The session still lists the finished transfer until this callback returns.
            self.emit("pendingFileTransfersChanged",
                      session.outstandingFileTransfers.filter { $0 !== fileTransfer }.map(\.dictionary))
        }
    }

    public func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The system deletes the file when this method returns: move it now.
        do {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("wearable_connectivity", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(file.fileURL.lastPathComponent)
            try FileManager.default.moveItem(at: file.fileURL, to: destination)
            emit("fileReceived", ["path": destination.path, "metadata": file.metadata ?? [:]])
        } catch {
            var event: [String: Any] = ["code": "fileStoreFailed", "message": error.localizedDescription]
            event["transferId"] = file.metadata?[transferIdKey] as? String
            emit("error", event)
        }
    }
}

// MARK: - Payloads

private extension WCSession {
    var pairedWatch: [String: Any] {
        [
            "isPaired": isPaired,
            "isWatchAppInstalled": isWatchAppInstalled,
            "isComplicationEnabled": isComplicationEnabled,
        ]
    }
}

private extension WCSessionUserInfoTransfer {
    var id: String? { userInfo[transferIdKey] as? String }

    var dictionary: [String: Any] {
        [
            "userInfo": userInfo,
            "isComplication": isCurrentComplicationInfo,
            "isTransferring": isTransferring,
        ]
    }
}

private extension WCSessionFileTransfer {
    var id: String? { file.metadata?[transferIdKey] as? String }

    var dictionary: [String: Any] {
        var dictionary: [String: Any] = [
            "path": file.fileURL.path,
            "metadata": file.metadata ?? [:],
            "isTransferring": isTransferring,
        ]
        dictionary["progress"] = progress.fraction
        return dictionary
    }
}

private extension Progress {
    /// 0..1, `nil` while the total is unknown.
    var fraction: Double? {
        totalUnitCount > 0 ? fractionCompleted : nil
    }
}
