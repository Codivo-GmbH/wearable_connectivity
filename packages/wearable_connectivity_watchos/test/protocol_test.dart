import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wearable_connectivity_watchos/src/protocol.dart';

void main() {
  final swift = File('ios/wearable_connectivity_watchos/Sources/'
          'wearable_connectivity_watchos/WearableConnectivityWatchOSPlugin.swift')
      .readAsStringSync();

  test('the Swift plugin uses the Dart channel names', () {
    expect(swift, contains('name: "$methodChannelName"'));
    expect(swift, contains('name: "$eventChannelName"'));
  });

  test('the Swift plugin handles every Dart method', () {
    for (final method in Method.values.map((m) => m.name)) {
      expect(
          swift.contains('case "$method":') ||
              swift.contains('call.method == "$method"'),
          isTrue,
          reason: method);
    }
  });

  test('the Swift plugin sends only events Dart handles, and all of them', () {
    final sent = RegExp(r'(?:emit|invokeMethod)\("(\w+)"')
        .allMatches(swift)
        .map((m) => m[1])
        .toSet();
    expect(sent, Event.values.map((e) => e.name).toSet());
  });

  test('the Swift plugin uses the same transfer id key', () {
    expect(swift, contains('"$transferIdKey"'));
  });
}
