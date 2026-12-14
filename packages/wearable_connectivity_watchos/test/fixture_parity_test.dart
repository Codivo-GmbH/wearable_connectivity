import 'package:flutter_test/flutter_test.dart';

import 'fixtures/demo.pb.dart';

void main() {
  // The same bytes WatchObjectTransferTests.swift asserts for the Swift side.
  const fixture = [0x0A, 0x04, 0x64, 0x69, 0x76, 0x65, 0x10, 0xBA, 0x0E];

  test('Dart encodes the shared fixture like Swift', () {
    expect(Demo(name: 'dive', depthCm: 1850).writeToBuffer(), fixture);
  });

  test('Dart decodes the shared fixture', () {
    final demo = Demo.fromBuffer(fixture);
    expect(demo.name, 'dive');
    expect(demo.depthCm, 1850);
    expect(demo.info_.qualifiedMessageName, 'fixture.Demo');
  });
}
