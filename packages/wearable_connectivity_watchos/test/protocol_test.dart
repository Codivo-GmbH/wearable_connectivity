import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wearable_connectivity_watchos/src/protocol.dart';

// Pigeon generates the channel contract for both sides; only the transfer id
// key inside the free payloads is shared by hand.
void main() {
  test('the Swift plugin uses the same transfer id key', () {
    final swift = File('ios/wearable_connectivity_watchos/Sources/'
            'wearable_connectivity_watchos/WearableConnectivityWatchOSPlugin.swift')
        .readAsStringSync();
    expect(swift, contains('"$transferIdKey"'));
  });
}
