import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wearable_connectivity_watchos/src/protocol.dart';

// Pigeon generates the channel contract for both sides; only the reserved keys
// inside the free payloads are shared by hand.
void main() {
  final sources = {
    'the Swift plugin':
        'ios/wearable_connectivity_watchos/Sources/'
        'wearable_connectivity_watchos/WearableConnectivityWatchOSPlugin.swift',
    'WearableConnectivityKit':
        'watchos/Sources/WearableConnectivityKit/Protocol.swift',
  };
  for (final MapEntry(key: name, value: path) in sources.entries) {
    test('$name uses the same reserved keys', () {
      final swift = File(path).readAsStringSync();
      expect(swift, contains('"$transferIdKey"'));
      expect(swift, contains('"$ackKey"'));
    });
  }
}
