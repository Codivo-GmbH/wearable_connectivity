import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'package:wearable_connectivity/wearable_connectivity.dart';
import 'package:wearable_connectivity_platform_interface/wearable_connectivity_platform_interface.dart';

class _FakePlatform extends WearableConnectivityPlatform {
  final files = StreamController<ReceivedWatchFile>.broadcast();
  final transfers = <(File, Map<String, dynamic>, WatchDevice?)>[];
  final messageDevices = <WatchDevice?>[];

  @override
  Stream<ReceivedWatchFile> get fileReceived => files.stream;

  @override
  Future<String> transferFile(File file,
      {Map<String, dynamic> metadata = const {}, WatchDevice? device}) async {
    transfers.add((file, metadata, device));
    return 'id${transfers.length}';
  }

  @override
  Future<void> sendMessage(Map<String, dynamic> message,
      {WatchDevice? device}) async {
    messageDevices.add(device);
  }

  @override
  Future<bool> isReachable() async => true;
}

void main() {
  late _FakePlatform platform;
  const connectivity = WearableConnectivity();
  final timestamp = Timestamp.fromDateTime(DateTime.utc(2026, 12, 14, 8));

  setUp(() {
    platform = _FakePlatform();
    WearableConnectivityPlatform.instance = platform;
  });

  File tempFile(List<int> bytes) {
    final file = File('${Directory.systemTemp.createTempSync().path}/f')
      ..writeAsBytesSync(bytes);
    addTearDown(() {
      if (file.parent.existsSync()) file.parent.deleteSync(recursive: true);
    });
    return file;
  }

  test('delegates to the registered platform', () async {
    expect(await connectivity.isReachable(), isTrue);
  });

  test('transferObject writes the bytes and the type', () async {
    final id = await connectivity.transferObject(timestamp);

    final (file, metadata, device) = platform.transfers.single;
    expect(id, 'id1');
    expect(device, isNull);
    expect(file.readAsBytesSync(), timestamp.writeToBuffer());
    expect(metadata, {'wo_type': 'google.protobuf.Timestamp'});
    file.deleteSync();
  });

  test('device is passed through to the platform', () async {
    const watch = WatchDevice(id: 'node-2');
    await connectivity.sendMessage({}, device: watch);
    await connectivity.transferObject(timestamp, device: watch);

    expect(platform.messageDevices.single, same(watch));
    final (file, _, device) = platform.transfers.single;
    expect(device, same(watch));
    file.deleteSync();
  });

  test('objectReceived decodes its type and skips other types and plain files',
      () async {
    final received = connectivity.objectReceived(Timestamp.new).first;

    platform.files
      ..add(ReceivedWatchFile(file: tempFile([1, 2, 3])))
      ..add(ReceivedWatchFile(
          file: tempFile([0x08, 0x01]),
          metadata: const {'wo_type': 'fixture.Other'}))
      ..add(ReceivedWatchFile(
          file: tempFile(timestamp.writeToBuffer()),
          metadata: const {'wo_type': 'google.protobuf.Timestamp'}));

    expect(await received, timestamp);
  });

  test('objectReceived emits an error for an undecodable file of its type',
      () async {
    final received = connectivity.objectReceived(Timestamp.new).first;
    platform.files.add(ReceivedWatchFile(
        file: tempFile([0xFF, 0xFF, 0xFF]),
        metadata: const {'wo_type': 'google.protobuf.Timestamp'}));
    await expectLater(received, throwsA(isA<Exception>()));
  });

  test('objectReceived deletes the file and its folder, also if undecodable',
      () async {
    final good = tempFile(timestamp.writeToBuffer());
    final bad = tempFile([0xFF, 0xFF, 0xFF]);
    const metadata = {'wo_type': 'google.protobuf.Timestamp'};
    final received = connectivity.objectReceived(Timestamp.new).take(2).toList();

    platform.files
      ..add(ReceivedWatchFile(file: good, metadata: metadata))
      ..add(ReceivedWatchFile(file: bad, metadata: metadata));
    await expectLater(received, throwsA(isA<Exception>()));
    await pumpEventQueue();

    expect(good.parent.existsSync(), isFalse);
    expect(bad.parent.existsSync(), isFalse);
  });

  test('fileReceived emits plain files only', () async {
    final files = <ReceivedWatchFile>[];
    final subscription = connectivity.fileReceived.listen(files.add);

    platform.files
      ..add(ReceivedWatchFile(
          file: tempFile(timestamp.writeToBuffer()),
          metadata: const {'wo_type': 'google.protobuf.Timestamp'}))
      ..add(ReceivedWatchFile(file: tempFile([1]), metadata: const {'k': 'v'}));
    await pumpEventQueue();
    await subscription.cancel();

    expect(files.single.metadata, {'k': 'v'});
  });
}
