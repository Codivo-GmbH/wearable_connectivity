import Combine
import SwiftUI
import WatchConnectivity
import WearableConnectivityKit

/// Native counterpart of the example app, built only on `WearableConnectivity`.
/// Every action and every received item writes one `[watch]` log line.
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
    private let connectivity = WearableConnectivity()
    private var subscriptions: Set<AnyCancellable> = []
    private var objectCount: Int32 = 0

    override init() {
        super.init()
        // Hand-written WatchConnectivity code still sees every callback.
        connectivity.delegate = self
        subscribe()
        Task {
            do {
                try await connectivity.activate()
                write("activated")
            } catch {
                write("activation failed: \(error.localizedDescription)")
            }
        }
    }

    private func write(_ line: String) {
        print("[watch] \(line)")
        DispatchQueue.main.async { self.log.insert(line, at: 0) }
    }

    private var now: String { Date.now.formatted(date: .omitted, time: .standard) }

    private func subscribe() {
        connectivity.reachability.sink { [unowned self] in write("reachable: \($0)") }.store(in: &subscriptions)
        connectivity.messages.sink { [unowned self] message in
            write("message\(message.expectsReply ? " (expects reply)" : ""): \(message.data)")
            guard let reply = message.reply, replyToMessages else { return }
            // Lets the phone test its reply timeout.
            let delay: TimeInterval = message.data["delayReply"] as? Bool == true ? 3 : 0
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                _ = reply(["echo": message.data])
                self.write("replied after \(Int(delay)) s")
            }
        }.store(in: &subscriptions)
        connectivity.applicationContexts.sink { [unowned self] in write("applicationContext: \($0)") }.store(in: &subscriptions)
        connectivity.userInfos.sink { [unowned self] in write("userInfo: \($0)") }.store(in: &subscriptions)
        connectivity.fileTransferEvents.filter(\.isTerminal).sink { [unowned self] event in
            write("transfer \(event.id.prefix(6)): \(event.state), confirmed: \(event.confirmed), error: \(event.error ?? "none")")
        }.store(in: &subscriptions)
        connectivity.files.sink { [unowned self] file in
            let size = (try? FileManager.default.attributesOfItem(atPath: file.url.path)[.size] as? Int) ?? 0
            write("file: \(file.url.lastPathComponent), \(size) bytes, metadata: \(file.metadata)")
            try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent())
        }.store(in: &subscriptions)
        connectivity.objects(Example_Greeting.self).sink { [unowned self] greeting in
            write("object: \(greeting.text) from \(greeting.sender), count \(greeting.count)")
        }.store(in: &subscriptions)
        connectivity.errors.sink { [unowned self] in write("error \($0.code): \($0.message)") }.store(in: &subscriptions)
    }

    // MARK: Actions

    func sendMessage(reply: Bool) {
        let message = ["text": "watch \(now)"]
        guard reply else {
            do {
                try connectivity.sendMessage(message)
                write("sendMessage -> done")
            } catch {
                write("sendMessage failed: \(error.localizedDescription)")
            }
            return
        }
        Task {
            do {
                write("reply: \(try await connectivity.sendMessageWithReply(message))")
            } catch {
                write("sendMessage + reply failed: \(error.localizedDescription)")
            }
        }
    }

    func updateApplicationContext() {
        do {
            try connectivity.updateApplicationContext(["text": "watch \(now)"])
            write("updateApplicationContext -> done")
        } catch {
            write("updateApplicationContext failed: \(error.localizedDescription)")
        }
    }

    func transferUserInfo() {
        let id = connectivity.transferUserInfo(["text": "watch \(now)"])
        write("transferUserInfo -> queued \(id.prefix(6))")
    }

    func transferFile() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("watch_\(UUID().uuidString).bin")
        do {
            try Data((0..<(1 << 20)).map { _ in UInt8.random(in: 0...255) }).write(to: url)
            let id = connectivity.transferFile(url, metadata: ["name": "watch sample"])
            write("transferFile -> queued \(id.prefix(6))")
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
            let id = try connectivity.transferObject(greeting)
            write("transferObject -> queued \(id.prefix(6)) (count \(objectCount))")
        } catch {
            write("transferObject failed: \(error.localizedDescription)")
        }
    }

    // MARK: WCSessionDelegate (forwarded by the service)

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        write("delegate: activation \(activationState.rawValue)")
    }
}
