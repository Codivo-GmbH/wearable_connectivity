import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wearable_connectivity_platform_interface/wearable_connectivity_platform_interface.dart';
import 'package:wearable_connectivity_watchos/src/protocol.dart';
import 'package:wearable_connectivity_watchos/wearable_connectivity_watchos.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const methods = MethodChannel(methodChannelName);

  late WearableConnectivityWatchOS watch;
  late List<MethodCall> calls;
  late Map<Method, Object? Function(MethodCall)> answers;

  /// Delivers a native event to the Dart side.
  Future<void> emit(Event event, [Object? arguments]) async {
    final data = const StandardMethodCodec()
        .encodeMethodCall(MethodCall(event.name, arguments));
    await messenger.handlePlatformMessage(eventChannelName, data, (_) {});
  }

  setUp(() {
    watch = WearableConnectivityWatchOS.forTesting();
    calls = [];
    answers = {};
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return answers[Method.values.byName(call.method)]?.call(call);
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(methods, null));

  test('registerWith makes the shared instance the platform', () {
    WearableConnectivityWatchOS.registerWith();
    expect(WearableConnectivityPlatform.instance,
        same(WearableConnectivityWatchOS.instance));
  });

  group('activation', () {
    test('activate completes with the native result', () async {
      await watch.activate();
      expect(calls.single.method, Method.activate.name);
    });

    test('activate throws the native activation error', () async {
      answers[Method.activate] = (_) =>
          throw PlatformException(code: 'activationFailed', message: 'no');
      await expectLater(watch.activate(),
          throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'activationFailed')));
    });

    test('events reach a listener subscribed before activate', () async {
      final states = <bool>[];
      watch.reachabilityChanged.listen(states.add);
      await emit(Event.reachabilityChanged, true);
      await watch.activate();
      expect(states, [true]);
    });

    test('isSupported, isReachable and activationState', () async {
      answers[Method.isSupported] = (_) => true;
      answers[Method.isReachable] = (_) => true;
      answers[Method.activationState] = (_) => 2;
      expect(await watch.isSupported(), isTrue);
      expect(await watch.isReachable(), isTrue);
      expect(await watch.activationState(), WatchActivationState.activated);
    });

    test('activation state changes are emitted', () async {
      final states = <WatchActivationState>[];
      watch.activationStateChanged.listen(states.add);
      await emit(Event.activationStateChanged, 1);
      expect(states, [WatchActivationState.inactive]);
    });
  });

  group('devices and paired watch', () {
    const paired = {
      'isPaired': true,
      'isWatchAppInstalled': true,
      'isComplicationEnabled': false,
    };

    test('devices has one "paired" entry when a watch is paired', () async {
      answers[Method.pairedWatch] = (_) => paired;
      final devices = await watch.devices();
      expect(devices.single.id, 'paired');
      expect(devices.single.isAppInstalled, isTrue);
      expect(devices.single.name, isNull);
    });

    test('devices is empty without a paired watch', () async {
      answers[Method.pairedWatch] = (_) => {...paired, 'isPaired': false};
      expect(await watch.devices(), isEmpty);
    });

    test('paired watch changes are emitted', () async {
      final watches = <PairedWatch>[];
      watch.pairedWatchChanged.listen(watches.add);
      await emit(Event.pairedWatchChanged, paired);
      expect(watches.single.isWatchAppInstalled, isTrue);
      expect(watches.single.isComplicationEnabled, isFalse);
    });
  });

  group('messages', () {
    test('sendMessage sends the message without a reply id', () async {
      await watch.sendMessage({'a': 1});
      expect(calls.single.method, Method.sendMessage.name);
      expect(calls.single.arguments, {'message': {'a': 1}});
    });

    test('sendMessage throws WatchMessageException when not reachable', () async {
      answers[Method.sendMessage] = (_) =>
          throw PlatformException(code: 'notReachable', message: 'away');
      await expectLater(watch.sendMessage({}),
          throwsA(isA<WatchMessageException>().having((e) => e.code, 'code', 'notReachable')));
    });

    test('a late send error of sendMessage goes to errors', () async {
      final errors = <WatchConnectivityError>[];
      watch.errors.listen(errors.add);
      await emit(Event.messageError, {'code': 'sendFailed', 'message': 'lost'});
      expect(errors.single.code, 'sendFailed');
      expect(errors.single.transferId, isNull);
    });

    test('sendMessageWithReply completes with the reply', () async {
      answers[Method.sendMessage] = (call) {
        final id = (call.arguments as Map)['replyId'];
        scheduleMicrotask(() => emit(Event.messageReply, {
              'replyId': id,
              'reply': {
                'ok': true,
                'nested': {'list': [1, {'b': 2}]},
              },
            }));
        return null;
      };
      final reply = await watch.sendMessageWithReply({'q': 1});
      expect(reply, {
        'ok': true,
        'nested': {'list': [1, {'b': 2}]},
      });
      expect(reply['nested'], isA<Map<String, dynamic>>());
      expect(((reply['nested'] as Map)['list'] as List)[1], isA<Map<String, dynamic>>());
      expect((calls.single.arguments as Map)['message'], {'q': 1});
    });

    test('sendMessageWithReply throws at once when not reachable', () async {
      answers[Method.sendMessage] = (_) =>
          throw PlatformException(code: 'notReachable', message: 'away');
      await expectLater(watch.sendMessageWithReply({}),
          throwsA(isA<WatchMessageException>().having((e) => e.code, 'code', 'notReachable')));
    });

    test('sendMessageWithReply throws the send error', () async {
      answers[Method.sendMessage] = (call) {
        final id = (call.arguments as Map)['replyId'];
        // Arrives before the method call returns.
        emit(Event.messageError, {'replyId': id, 'code': 'sendFailed', 'message': 'lost'});
        return null;
      };
      final errors = <WatchConnectivityError>[];
      watch.errors.listen(errors.add);
      await expectLater(watch.sendMessageWithReply({}),
          throwsA(isA<WatchMessageException>().having((e) => e.code, 'code', 'sendFailed')));
      expect(errors, isEmpty);
    });

    test('sendMessageWithReply times out in Dart and ignores a late reply', () async {
      String? id;
      answers[Method.sendMessage] = (call) {
        id = (call.arguments as Map)['replyId'] as String;
        return null;
      };
      await expectLater(
          watch.sendMessageWithReply({}, timeout: const Duration(milliseconds: 10)),
          throwsA(isA<WatchMessageException>().having((e) => e.code, 'code', 'timeout')));
      await emit(Event.messageReply, {'replyId': id, 'reply': {}});
    });

    test('a send error after the Dart timeout goes to errors', () async {
      String? id;
      answers[Method.sendMessage] = (call) {
        id = (call.arguments as Map)['replyId'] as String;
        return null;
      };
      final errors = <WatchConnectivityError>[];
      watch.errors.listen(errors.add);
      await expectLater(
          watch.sendMessageWithReply({}, timeout: const Duration(milliseconds: 10)),
          throwsA(isA<WatchMessageException>()));
      await emit(Event.messageError, {'replyId': id, 'code': 'sendFailed', 'message': 'late'});
      expect(errors.single.code, 'sendFailed');
    });

    test('reply maps a native error to WatchMessageException', () async {
      answers[Method.replyMessage] = (_) =>
          throw PlatformException(code: 'replyExpired', message: 'gone');
      final messages = <WatchMessage>[];
      watch.messageReceived.listen(messages.add);
      await emit(Event.messageReceived, {'message': {}, 'replyId': 'r1'});
      await expectLater(messages.single.reply!({}),
          throwsA(isA<WatchMessageException>().having((e) => e.code, 'code', 'replyExpired')));
    });

    test('a received message without reply id has no reply callback', () async {
      final messages = <WatchMessage>[];
      watch.messageReceived.listen(messages.add);
      await emit(Event.messageReceived, {'message': {'a': 1}});
      expect(messages.single.data, {'a': 1});
      expect(messages.single.reply, isNull);
    });

    test('replying to a received message sends replyMessage', () async {
      final messages = <WatchMessage>[];
      watch.messageReceived.listen(messages.add);
      await emit(Event.messageReceived, {'message': {}, 'replyId': 'r1'});
      await messages.single.reply!({'answer': 42});
      expect(calls.single.method, Method.replyMessage.name);
      expect(calls.single.arguments, {'replyId': 'r1', 'reply': {'answer': 42}});
    });
  });

  group('application context', () {
    test('read, update and receive', () async {
      answers[Method.applicationContext] = (_) => {'mine': 1};
      answers[Method.receivedApplicationContext] = (_) => {'theirs': 2};
      expect(await watch.applicationContext(), {'mine': 1});
      expect(await watch.receivedApplicationContext(), {'theirs': 2});

      await watch.updateApplicationContext({'mine': 3});
      expect(calls.last.method, Method.updateApplicationContext.name);
      expect(calls.last.arguments, {'context': {'mine': 3}});

      final received = <Map<String, dynamic>>[];
      watch.applicationContextReceived.listen(received.add);
      await emit(Event.applicationContextReceived, {'theirs': 4});
      expect(received, [{'theirs': 4}]);
    });

    test('an empty context is an empty map', () async {
      expect(await watch.applicationContext(), isEmpty);
    });
  });

  group('user info', () {
    test('transferUserInfo carries the returned id as wc_id', () async {
      final id = await watch.transferUserInfo({'a': 1});
      expect(calls.single.method, Method.transferUserInfo.name);
      expect(calls.single.arguments, {
        'userInfo': {'a': 1, 'wc_id': id},
        'complication': false,
      });
    });

    test('transferComplicationUserInfo sets the complication flag', () async {
      await watch.transferComplicationUserInfo({'a': 1});
      expect((calls.single.arguments as Map)['complication'], isTrue);
    });

    test('received user info is delivered without wc_id', () async {
      final received = <Map<String, dynamic>>[];
      watch.userInfoReceived.listen(received.add);
      await emit(Event.userInfoReceived, {'a': 1, 'wc_id': 'x'});
      expect(received, [{'a': 1}]);
    });

    test('pending list, its changes and cancel', () async {
      final transfer = {
        'userInfo': {'a': 1, 'wc_id': 'u1'},
        'isComplication': false,
        'isTransferring': true,
      };
      answers[Method.pendingUserInfoTransfers] = (_) => [transfer];
      final pending = await watch.pendingUserInfoTransfers();
      expect(pending.single.id, 'u1');
      expect(pending.single.userInfo, {'a': 1});
      expect(pending.single.isTransferring, isTrue);

      final changes = <List<WatchUserInfoTransfer>>[];
      watch.pendingUserInfoTransfersChanged.listen(changes.add);
      await emit(Event.pendingUserInfoTransfersChanged, [transfer]);
      expect(changes.single.single.id, 'u1');

      await watch.cancelUserInfoTransfer('u1');
      expect(calls.last.method, Method.cancelUserInfoTransfer.name);
      expect(calls.last.arguments, {'id': 'u1'});
    });

    test('a finished transfer is emitted; a failed one also on errors', () async {
      final finished = <WatchUserInfoTransfer>[];
      final errors = <WatchConnectivityError>[];
      watch.userInfoTransferFinished.listen(finished.add);
      watch.errors.listen(errors.add);
      const transfer = {
        'userInfo': {'wc_id': 'u1'},
        'isComplication': false,
        'isTransferring': false,
      };
      await emit(Event.userInfoTransferFinished, transfer);
      await emit(Event.userInfoTransferFinished, {...transfer, 'error': 'lost'});

      expect(finished.map((t) => t.error), [null, 'lost']);
      expect(errors.single.transferId, 'u1');
      expect(errors.single.code, 'userInfoTransferFailed');
    });

    test('remainingComplicationUserInfoTransfers', () async {
      answers[Method.remainingComplicationUserInfoTransfers] = (_) => 7;
      expect(await watch.remainingComplicationUserInfoTransfers(), 7);
    });
  });

  group('files', () {
    test('transferFile sends path and metadata with wc_id', () async {
      final id = await watch.transferFile(File('/tmp/a.bin'), metadata: {'k': 'v'});
      expect(calls.single.method, Method.transferFile.name);
      expect(calls.single.arguments, {
        'path': '/tmp/a.bin',
        'metadata': {'k': 'v', 'wc_id': id},
      });
    });

    test('transfer ids are unique', () async {
      final a = await watch.transferFile(File('/tmp/a'));
      final b = await watch.transferFile(File('/tmp/a'));
      expect(a, isNot(b));
    });

    test('cancelFileTransfer', () async {
      await watch.cancelFileTransfer('f1');
      expect(calls.single.method, Method.cancelFileTransfer.name);
      expect(calls.single.arguments, {'id': 'f1'});
    });

    test('progress, completed, failed and cancelled events', () async {
      final events = <WatchFileTransferEvent>[];
      watch.fileTransferEvents.listen(events.add);
      await emit(Event.fileTransfer,
          {'id': 'f1', 'state': 'inProgress', 'progress': 0.25});
      await emit(Event.fileTransfer, {'id': 'f1', 'state': 'completed'});
      await emit(Event.fileTransfer, {'id': 'f2', 'state': 'failed', 'error': 'disk'});
      await emit(Event.fileTransfer, {'id': 'f3', 'state': 'cancelled'});

      expect(events[0].progress, 0.25);
      expect(events.map((e) => e.state), [
        WatchTransferState.inProgress,
        WatchTransferState.completed,
        WatchTransferState.failed,
        WatchTransferState.cancelled,
      ]);
      expect(events[2].id, 'f2');
      expect(events[2].error, 'disk');
    });

    test('pending list and its changes', () async {
      final transfer = {
        'path': '/tmp/a.bin',
        'metadata': {'k': 'v', 'wc_id': 'f1'},
        'isTransferring': true,
        'progress': 0.5,
      };
      answers[Method.pendingFileTransfers] = (_) => [transfer];
      final pending = await watch.pendingFileTransfers();
      expect(pending.single.id, 'f1');
      expect(pending.single.metadata, {'k': 'v'});
      expect(pending.single.file.path, '/tmp/a.bin');
      expect(pending.single.progress, 0.5);

      final changes = <List<WatchFileTransfer>>[];
      watch.pendingFileTransfersChanged.listen(changes.add);
      await emit(Event.pendingFileTransfersChanged, <Object>[]);
      expect(changes.single, isEmpty);
    });

    test('a received file keeps wo_type and drops wc_id', () async {
      final files = <ReceivedWatchFile>[];
      watch.fileReceived.listen(files.add);
      await emit(Event.fileReceived, {
        'path': '/tmp/in.pb',
        'metadata': {'wo_type': 'fixture.Demo', 'wc_id': 'x'},
      });
      expect(files.single.file.path, '/tmp/in.pb');
      expect(files.single.metadata, {'wo_type': 'fixture.Demo'});
    });

    test('a file that could not be stored goes to errors', () async {
      final errors = <WatchConnectivityError>[];
      watch.errors.listen(errors.add);
      await emit(Event.error, {'code': 'fileStoreFailed', 'message': 'full'});
      expect(errors.single.code, 'fileStoreFailed');
    });
  });
}
