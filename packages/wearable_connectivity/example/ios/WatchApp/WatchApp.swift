import SwiftUI
import WatchConnectivity
import WatchObjectTransfer

/// Native counterpart of the example app. Every action and every received
/// item writes one `[watch]` log line.
@main
struct WatchApp: App {
    @StateObject private var session = WatchSession()

    var body: some Scene {
        WindowGroup {
            List {
                Toggle("Reply to messages", isOn: $session.replyToMessages)
                Button("sendMessage") { session.sendMessage(reply: false) }
                Button("sendMessage + reply") { session.sendMessage(reply: true) }
                Button("updateApplicationContext") { session.updateApplicationContext() }
                Button("transferUserInfo") { session.transferUserInfo() }
                Button("transferFile 1 MB") { session.transferFile() }
                Button("transferObject") { session.transferObject() }
                Section("Log") {
                    ForEach(Array(session.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.footnote)
                    }
                }
            }
        }
    }
}

final class WatchSession: NSObject, ObservableObject, WCSessionDelegate {
    @Published var log: [String] = []
    @Published var replyToMessages = true
    private var objectCount: Int32 = 0

    override init() {
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private func write(_ line: String) {
        print("[watch] \(line)")
        DispatchQueue.main.async { self.log.insert(line, at: 0) }
    }

    private var now: String { Date.now.formatted(date: .omitted, time: .standard) }

    // MARK: Actions

    func sendMessage(reply: Bool) {
        let name = reply ? "sendMessage + reply" : "sendMessage"
        WCSession.default.sendMessage(["text": "watch \(now)"], replyHandler: reply ? { self.write("reply: \($0)") } : nil) {
            self.write("\(name) failed: \($0.localizedDescription)")
        }
        if !reply { write("sendMessage -> done") }
    }

    func updateApplicationContext() {
        do {
            try WCSession.default.updateApplicationContext(["text": "watch \(now)"])
            write("updateApplicationContext -> done")
        } catch {
            write("updateApplicationContext failed: \(error.localizedDescription)")
        }
    }

    func transferUserInfo() {
        WCSession.default.transferUserInfo(["text": "watch \(now)"])
        write("transferUserInfo -> queued")
    }

    func transferFile() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("watch_\(UUID().uuidString).bin")
        do {
            try Data((0..<(1 << 20)).map { _ in UInt8.random(in: 0...255) }).write(to: url)
            WCSession.default.transferFile(url, metadata: ["name": "watch sample"])
            write("transferFile -> queued")
        } catch {
            write("transferFile failed: \(error.localizedDescription)")
        }
    }

    func transferObject() {
        objectCount += 1
        var greeting = Example_Greeting()
        greeting.text = "Hello phone"
        greeting.sender = "watch"
        greeting.count = objectCount
        do {
            try WCSession.default.transferObject(greeting)
            write("transferObject -> queued (count \(objectCount))")
        } catch {
            write("transferObject failed: \(error.localizedDescription)")
        }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        write("activation: \(activationState.rawValue) error: \(error?.localizedDescription ?? "none")")
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        write("reachable: \(session.isReachable)")
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        write("message: \(message)")
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        write("message (expects reply): \(message)")
        guard replyToMessages else { return }
        // Lets the phone test its reply timeout.
        let delay: TimeInterval = message["delayReply"] as? Bool == true ? 3 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            replyHandler(["echo": message])
            self.write("replied after \(Int(delay)) s")
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        write("applicationContext: \(applicationContext)")
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        write("userInfo: \(userInfo)")
    }

    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        write("userInfo transfer finished, error: \(error?.localizedDescription ?? "none")")
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        write("file transfer finished, error: \(error?.localizedDescription ?? "none")")
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The system deletes the file when this method returns.
        do {
            if let greeting = try file.object(Example_Greeting.self) {
                write("object: \(greeting.text) from \(greeting.sender), count \(greeting.count)")
                return
            }
            let size = try FileManager.default.attributesOfItem(atPath: file.fileURL.path)[.size] as? Int ?? 0
            write("file: \(file.fileURL.lastPathComponent), \(size) bytes, metadata: \(file.metadata ?? [:])")
        } catch {
            write("file failed: \(error.localizedDescription)")
        }
    }
}
