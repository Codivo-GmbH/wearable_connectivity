import XCTest

@testable import WearableConnectivityKit

final class ProtocolTests: XCTestCase {
    func testAckRoundTripAndInternalPayloads() {
        let ack = WatchProtocol.ack("t1")

        XCTAssertEqual(ack as? [String: String], ["wc_ack": "t1"])
        XCTAssertEqual(WatchProtocol.ackId(of: ack), "t1")
        XCTAssertTrue(WatchProtocol.isInternal(ack))
        XCTAssertFalse(WatchProtocol.isInternal(["wc_id": "t1", "a": 1]))
    }

    func testStrippingTransferIdKeepsTheRest() {
        let stripped = WatchProtocol.strippingTransferId(["wc_id": "t1", "wo_type": "x.Y"])

        XCTAssertEqual(stripped as? [String: String], ["wo_type": "x.Y"])
    }

    func testReplyIsDeliveredOnceAcrossThreads() {
        let lock = NSLock()
        var replies: [[String: Any]] = []
        let message = WatchMessage(data: [:], replyHandler: { reply in
            lock.lock()
            replies.append(reply)
            lock.unlock()
        })
        var delivered = [Bool](repeating: false, count: 50)
        DispatchQueue.concurrentPerform(iterations: 50) { index in
            let result = message.reply!(["n": index])
            lock.lock()
            delivered[index] = result
            lock.unlock()
        }

        XCTAssertEqual(replies.count, 1)
        XCTAssertEqual(delivered.filter { $0 }.count, 1)
    }

    func testMessageWithoutHandlerExpectsNoReply() {
        XCTAssertFalse(WatchMessage(data: [:], replyHandler: nil).expectsReply)
    }

    // MARK: - TransferConfirmations

    func testAckWhileInProgressConfirmsTheLaterCompleted() {
        var confirmations = TransferConfirmations()
        confirmations.register("t")

        XCTAssertFalse(confirmations.confirmed(after: .inProgress, id: "t"))
        XCTAssertFalse(confirmations.confirm("t"))
        XCTAssertTrue(confirmations.confirmed(after: .completed, id: "t"))
        // Entry gone: a duplicate ack is ignored.
        XCTAssertFalse(confirmations.confirm("t"))
    }

    func testAckBeforeAnyEvent() {
        var confirmations = TransferConfirmations()
        confirmations.register("t")

        XCTAssertFalse(confirmations.confirm("t"))
        XCTAssertTrue(confirmations.confirmed(after: .completed, id: "t"))
    }

    func testAckAfterCompletedAsksForOneExtraEvent() {
        var confirmations = TransferConfirmations()
        confirmations.register("t")

        XCTAssertFalse(confirmations.confirmed(after: .completed, id: "t"))
        XCTAssertTrue(confirmations.confirm("t"))
        XCTAssertFalse(confirmations.confirm("t"))
    }

    func testDuplicateAckBeforeCompletedIsIgnored() {
        var confirmations = TransferConfirmations()
        confirmations.register("t")

        XCTAssertFalse(confirmations.confirm("t"))
        XCTAssertFalse(confirmations.confirm("t"))
        XCTAssertTrue(confirmations.confirmed(after: .completed, id: "t"))
    }

    func testAckAfterFailedOrCancelledIsIgnored() {
        var confirmations = TransferConfirmations()
        for state in [WatchTransferState.failed, .cancelled] {
            confirmations.register("t")
            XCTAssertFalse(confirmations.confirmed(after: state, id: "t"))
            XCTAssertFalse(confirmations.confirm("t"))
            XCTAssertFalse(confirmations.confirmed(after: .completed, id: "t"))
        }
    }

    func testFailedAfterEarlyAckIsNotConfirmed() {
        var confirmations = TransferConfirmations()
        confirmations.register("t")

        XCTAssertFalse(confirmations.confirm("t"))
        XCTAssertFalse(confirmations.confirmed(after: .failed, id: "t"))
        XCTAssertFalse(confirmations.confirm("t"))
    }

    func testUnknownIdIsIgnored() {
        var confirmations = TransferConfirmations()

        XCTAssertFalse(confirmations.confirm("old"))
        XCTAssertFalse(confirmations.confirmed(after: .completed, id: "old"))
        XCTAssertFalse(confirmations.confirm("old"))
    }

    func testEventIsTerminalUnlessInProgress() {
        func event(_ state: WatchTransferState) -> WatchFileTransferEvent {
            WatchFileTransferEvent(id: "t", state: state, progress: nil, error: nil, confirmed: false)
        }

        XCTAssertFalse(event(.inProgress).isTerminal)
        XCTAssertTrue(event(.completed).isTerminal)
        XCTAssertTrue(event(.failed).isTerminal)
        XCTAssertTrue(event(.cancelled).isTerminal)
    }
}
