/// A node of the Wearable Data Layer (phone or watch).
class WearNode {
  const WearNode({
    required this.id,
    required this.displayName,
    required this.isNearby,
  });

  final String id;
  final String displayName;

  /// Whether the node is directly connected (not via the cloud).
  final bool isNearby;

  @override
  String toString() =>
      'WearNode(id: $id, displayName: $displayName, isNearby: $isNearby)';
}

/// The nodes that currently offer capability [name].
class WearCapabilityChange {
  const WearCapabilityChange({required this.name, required this.nodes});

  final String name;
  final List<WearNode> nodes;

  @override
  String toString() => 'WearCapabilityChange(name: $name, nodes: $nodes)';
}

/// A data item as stored in the Data Layer.
class WearDataItem {
  const WearDataItem({
    required this.nodeId,
    required this.path,
    required this.data,
  });

  /// The node that wrote the item.
  final String nodeId;
  final String path;
  final Map<String, dynamic> data;

  @override
  String toString() =>
      'WearDataItem(nodeId: $nodeId, path: $path, data: $data)';
}

/// A data item was changed or deleted.
class WearDataItemChange {
  const WearDataItemChange({
    required this.nodeId,
    required this.path,
    this.data,
    required this.deleted,
  });

  final String nodeId;
  final String path;

  /// `null` if [deleted].
  final Map<String, dynamic>? data;
  final bool deleted;

  @override
  String toString() =>
      'WearDataItemChange(nodeId: $nodeId, path: $path, data: $data, deleted: $deleted)';
}

/// Stores a transferred file in the receiver's shared storage at
/// `Download/<relativePath>/<fileName>` instead of the receive directory.
class WearFileStorage {
  const WearFileStorage({required this.relativePath, required this.fileName});

  final String relativePath;
  final String fileName;

  @override
  String toString() =>
      'WearFileStorage(relativePath: $relativePath, fileName: $fileName)';
}

/// A received file that was stored in shared storage ([WearFileStorage]).
class StoredWearFile {
  const StoredWearFile({required this.uri, this.metadata = const {}});

  /// `content://` URI of the stored file.
  final Uri uri;
  final Map<String, dynamic> metadata;

  @override
  String toString() => 'StoredWearFile(uri: $uri, metadata: $metadata)';
}
