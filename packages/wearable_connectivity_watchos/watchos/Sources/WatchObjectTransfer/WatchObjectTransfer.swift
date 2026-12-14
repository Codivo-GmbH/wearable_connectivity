import Foundation
import SwiftProtobuf

#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

/// Typed object transfer on top of `WCSession.transferFile`, the counterpart of
/// `transferObject` / `objectReceived` in the Flutter plugin.
public enum WatchObjectTransfer {
    /// Metadata key carrying the protobuf message name.
    /// Must match `WearableConnectivity.objectTypeKey` in Dart.
    public static let typeKey = "wo_type"

    /// Writes `object` to a temporary file and returns it with the metadata to transfer.
    public static func write<M: Message>(_ object: M) throws -> (url: URL, metadata: [String: Any]) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".pb")
        let data: Data = try object.serializedBytes()
        try data.write(to: url)
        return (url, [typeKey: M.protoMessageName])
    }

    /// Decodes a received file. Returns `nil` if it carries another type, e.g. a legacy file.
    public static func read<M: Message>(_ type: M.Type = M.self, from url: URL, metadata: [String: Any]?) throws -> M? {
        guard metadata?[typeKey] as? String == M.protoMessageName else { return nil }
        return try M(serializedBytes: Data(contentsOf: url))
    }
}

#if canImport(WatchConnectivity)
public extension WCSession {
    /// Queues `object` for background delivery to the counterpart app.
    @discardableResult
    func transferObject<M: Message>(_ object: M) throws -> WCSessionFileTransfer {
        let file = try WatchObjectTransfer.write(object)
        return transferFile(file.url, metadata: file.metadata)
    }
}

public extension WCSessionFile {
    /// The transferred object, or `nil` if this file carries another type.
    /// Call inside `session(_:didReceive:)`, the system deletes the file afterwards.
    func object<M: Message>(_ type: M.Type = M.self) throws -> M? {
        try WatchObjectTransfer.read(type, from: fileURL, metadata: metadata)
    }
}
#endif
