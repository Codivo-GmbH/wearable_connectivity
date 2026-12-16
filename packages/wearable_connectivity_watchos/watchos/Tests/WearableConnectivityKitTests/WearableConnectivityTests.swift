#if os(watchOS)
import Combine
import SwiftProtobuf
import WatchObjectTransfer
import WatchConnectivity
import XCTest

@testable import WearableConnectivityKit

private final class FakeTransport: SessionProtocol {
    var isReachable = true
    var sendError: Error?
    var messages: [[String: Any]] = []
    var userInfos: [[String: Any]] = []

    func sendMessage(_ message: [String: Any], replyHandler: (([String: Any]) -> Void)?, errorHandler: ((Error) -> Void)?) {
        messages.append(message)
        if let sendError { errorHandler?(sendError) }
    }

    func queueUserInfo(_ userInfo: [String: Any]) {
        userInfos.append(userInfo)
    }
}

private final class RecordingDelegate: NSObject, WCSessionDelegate {
    var calls: [String] = []
    var reply: [String: Any]?

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        calls.append("message")
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        calls.append("messageWithReply")
        if let reply { replyHandler(reply) }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        calls.append("userInfo")
    }
}

final class WearableConnectivityTests: XCTestCase {
    private var transport: FakeTransport!
    private var delegate: RecordingDelegate!
    private var service: WearableConnectivity!
    private var cancellables: Set<AnyCancellable> = []

    override func setUp() {
        transport = FakeTransport()
        delegate = RecordingDelegate()
        service = WearableConnectivity(session: .default, transport: transport)
        service.delegate = delegate
    }

    override func tearDown() {
        cancellables = []
    }

    private func receivedFile(named name: String = "data.bin") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + name)
        try Data([1, 2, 3]).write(to: url)
        return url
    }

    /// Lets the main-queue hops of the service run.
    private func drainMain() {
        let drained = expectation(description: "main queue")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }

    // MARK: - Received files

    func testStoredFileIsPublishedAndConfirmedByMessage() throws {
        let url = try receivedFile()
        var files: [ReceivedWatchFile] = []
        service.files.sink { files.append($0) }.store(in: &cancellables)

        service.received(fileURL: url, metadata: ["wc_id": "t1", "a": "b"])
        drainMain()

        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files.first?.metadata as? [String: String], ["a": "b"])
        XCTAssertEqual(try Data(contentsOf: files[0].url), Data([1, 2, 3]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(transport.messages as? [[String: String]], [["wc_ack": "t1"]])
        XCTAssertTrue(transport.userInfos.isEmpty)
    }

    func testFileTakenByTheDelegateIsConfirmedButNotPublished() {
        var files: [ReceivedWatchFile] = []
        service.files.sink { files.append($0) }.store(in: &cancellables)
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        service.received(fileURL: gone, metadata: ["wc_id": "t1"])
        drainMain()

        XCTAssertTrue(files.isEmpty)
        XCTAssertEqual(transport.messages as? [[String: String]], [["wc_ack": "t1"]])
    }

    func testMoveFailureReportsAnErrorAndSendsNoAck() {
        var errors: [WatchConnectivityError] = []
        service.errors.sink { errors.append($0) }.store(in: &cancellables)

        // Exists, but cannot be moved.
        service.received(fileURL: URL(fileURLWithPath: "/"), metadata: ["wc_id": "t1"])
        drainMain()

        XCTAssertEqual(errors.map(\.code), ["fileStoreFailed"])
        XCTAssertEqual(errors.first?.transferId, "t1")
        XCTAssertTrue(transport.messages.isEmpty)
        XCTAssertTrue(transport.userInfos.isEmpty)
    }

    func testFileWithoutTransferIdIsNotConfirmed() throws {
        service.received(fileURL: try receivedFile(), metadata: [:])

        XCTAssertTrue(transport.messages.isEmpty)
        XCTAssertTrue(transport.userInfos.isEmpty)
    }

    func testAckFallsBackToUserInfoWhenUnreachableOrSendFails() {
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        transport.isReachable = false
        service.received(fileURL: gone, metadata: ["wc_id": "t1"])

        transport.isReachable = true
        transport.sendError = WatchConnectivityError(code: "x", message: "x")
        service.received(fileURL: gone, metadata: ["wc_id": "t2"])

        XCTAssertEqual(transport.messages as? [[String: String]], [["wc_ack": "t2"]])
        XCTAssertEqual(transport.userInfos as? [[String: String]], [["wc_ack": "t1"], ["wc_ack": "t2"]])
    }

    func testObjectsDecodeTheirTypeAndFilesSkipThem() throws {
        let object = Google_Protobuf_StringValue("hi")
        let file = try WatchObjectTransfer.write(object)
        var files: [ReceivedWatchFile] = []
        var objects: [Google_Protobuf_StringValue] = []
        var others: [Google_Protobuf_Int32Value] = []
        service.files.sink { files.append($0) }.store(in: &cancellables)
        service.objects(Google_Protobuf_StringValue.self).sink { objects.append($0) }.store(in: &cancellables)
        service.objects(Google_Protobuf_Int32Value.self).sink { others.append($0) }.store(in: &cancellables)
        var stored: URL?
        service.fileSubject.sink { stored = $0.url }.store(in: &cancellables)

        service.received(fileURL: file.url, metadata: file.metadata.merging(["wc_id": "t1"]) { $1 })
        drainMain()

        XCTAssertEqual(objects, [object])
        XCTAssertTrue(files.isEmpty)
        XCTAssertTrue(others.isEmpty)
        let folder = try XCTUnwrap(stored).deletingLastPathComponent()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: - Messages and user info

    func testAcksAreNotForwardedOrPublished() {
        var messages: [WatchMessage] = []
        var userInfos: [[String: Any]] = []
        service.messages.sink { messages.append($0) }.store(in: &cancellables)
        service.userInfos.sink { userInfos.append($0) }.store(in: &cancellables)

        service.session(.default, didReceiveMessage: ["wc_ack": "t1"])
        service.session(.default, didReceiveUserInfo: ["wc_ack": "t1"])
        drainMain()

        XCTAssertTrue(delegate.calls.isEmpty)
        XCTAssertTrue(messages.isEmpty)
        XCTAssertTrue(userInfos.isEmpty)
    }

    func testUserInfoIsForwardedAndPublishedWithoutTransferId() {
        var userInfos: [[String: Any]] = []
        service.userInfos.sink { userInfos.append($0) }.store(in: &cancellables)

        service.session(.default, didReceiveUserInfo: ["wc_id": "t1", "a": "b"])
        drainMain()

        XCTAssertEqual(delegate.calls, ["userInfo"])
        XCTAssertEqual(userInfos as? [[String: String]], [["a": "b"]])
    }

    func testDelegateAndSubscribersShareOneReply() {
        delegate.reply = ["from": "delegate"]
        var replies: [[String: Any]] = []
        var subscriberDelivered: Bool?
        service.messages.sink { subscriberDelivered = $0.reply?(["from": "subscriber"]) }.store(in: &cancellables)

        service.session(.default, didReceiveMessage: ["q": 1]) { replies.append($0) }
        drainMain()

        XCTAssertEqual(delegate.calls, ["messageWithReply"])
        XCTAssertEqual(replies as? [[String: String]], [["from": "delegate"]])
        XCTAssertEqual(subscriberDelivered, false)
    }

    func testMessageWithoutReplyIsForwardedAndPublished() {
        var messages: [WatchMessage] = []
        service.messages.sink { messages.append($0) }.store(in: &cancellables)

        service.session(.default, didReceiveMessage: ["q": 1])
        drainMain()

        XCTAssertEqual(delegate.calls, ["message"])
        XCTAssertEqual(messages.count, 1)
        XCTAssertFalse(messages[0].expectsReply)
    }
}
#endif
