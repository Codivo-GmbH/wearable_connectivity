import 'dart:io';

import 'package:test/test.dart';
import 'package:wearable_connectivity_platform_interface/wearable_connectivity_platform_interface.dart';

class _Implementation extends WearableConnectivityPlatform {}

class _Impostor implements WearableConnectivityPlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('the default instance throws UnimplementedError', () {
    final platform = WearableConnectivityPlatform.instance;
    expect(platform.isSupported, throwsUnimplementedError);
    expect(platform.activate, throwsUnimplementedError);
    expect(() => platform.sendMessage({}), throwsUnimplementedError);
    expect(() => platform.messageReceived, throwsUnimplementedError);
    expect(() => platform.transferFile(File('x')), throwsUnimplementedError);
    expect(() => platform.errors, throwsUnimplementedError);
  });

  test('the store on the watch is unsupported by default', () async {
    final platform = _Implementation();
    expect(platform.canOpenAppStoreOnWatch, isFalse);
    await expectLater(
      platform.openAppStoreOnWatch(const WatchDevice(id: 'a')),
      throwsUnsupportedError,
    );
  });

  test('an implementation that extends the class can be registered', () {
    final implementation = _Implementation();
    WearableConnectivityPlatform.instance = implementation;
    expect(WearableConnectivityPlatform.instance, same(implementation));
  });

  test('an implementation that only implements the class is rejected', () {
    expect(
      () => WearableConnectivityPlatform.instance = _Impostor(),
      throwsA(isA<AssertionError>()),
    );
  });

  group('WatchFileTransferEvent', () {
    test('inProgress is not terminal', () {
      const event = WatchFileTransferEvent(
        id: 'a',
        state: WatchTransferState.inProgress,
        progress: 0.25,
      );
      expect(event.isTerminal, isFalse);
    });

    test('completed, failed and cancelled are terminal', () {
      for (final state in [
        WatchTransferState.completed,
        WatchTransferState.failed,
        WatchTransferState.cancelled,
      ]) {
        expect(
          WatchFileTransferEvent(id: 'a', state: state).isTerminal,
          isTrue,
        );
      }
    });
  });

  test('WatchMessage without a reply callback does not expect a reply', () {
    final message = WatchMessage(data: const {'a': 1});
    expect(message.expectsReply, isFalse);
    expect(
      WatchMessage(data: const {}, reply: (_) async {}).expectsReply,
      isTrue,
    );
  });
}
