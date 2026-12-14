import SwiftProtobuf
import XCTest

@testable import WatchObjectTransfer

final class WatchObjectTransferTests: XCTestCase {
    // Demo(name: "dive", depthCm: 1850) from test/fixtures/demo.proto, the same
    // bytes the Dart side asserts in test/fixture_parity_test.dart of the
    // wearable_connectivity_watchos package.
    let fixture = Data([0x0A, 0x04, 0x64, 0x69, 0x76, 0x65, 0x10, 0xBA, 0x0E])

    func testWriteProducesTheSharedFixture() throws {
        var object = Fixture_Demo()
        object.name = "dive"
        object.depthCm = 1850

        let file = try WatchObjectTransfer.write(object)

        XCTAssertEqual(try Data(contentsOf: file.url), fixture)
        XCTAssertEqual(file.metadata["wo_type"] as? String, "fixture.Demo")
    }

    func testReadDecodesItsTypeAndSkipsOtherFiles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fixture.write(to: url)
        let metadata: [String: Any] = ["wo_type": "fixture.Demo", "id": "abc"]

        let object: Fixture_Demo? = try WatchObjectTransfer.read(from: url, metadata: metadata)
        XCTAssertEqual(object?.name, "dive")
        XCTAssertEqual(object?.depthCm, 1850)

        XCTAssertNil(try WatchObjectTransfer.read(Google_Protobuf_BoolValue.self, from: url, metadata: metadata))
        XCTAssertNil(try WatchObjectTransfer.read(Fixture_Demo.self, from: url, metadata: nil))
    }
}
