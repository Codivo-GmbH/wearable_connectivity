import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wearable_connectivity_platform_interface/wearable_connectivity_platform_interface.dart';
import 'package:wearable_connectivity_watchos/src/messages.g.dart';
import 'package:wearable_connectivity_watchos/wearable_connectivity_watchos.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const prefix = 'dev.flutter.pigeon.wearable_connectivity_watchos';
  const hostCodec = WatchHostApi.pigeonChannelCodec;

  /// The native side's answer to each host call unless a test sets one.
  final defaults = <String, Object?>{
    'isSupported': false,
    'activate': null,
    'activationState': 0,
    'isReachable': false,
    'pairedWatch': PairedWatchMessage(
      isPaired: false,
      isWatchAppInstalled: false,
      isComplicationEnabled: false,
    ),
    'sendMessage': null,
    'replyMessage': null,
    'applicationContext': <String, Object?>{},
    'receivedApplicationContext': <String, Object?>{},
    'updateApplicationContext': null,
    'transferUserInfo': null,
    'remainingComplicationUserInfoTransfers': 0,
    'pendingUserInfoTransfers': <Object?>[],
    'cancelUserInfoTransfer': null,
    'transferFile': null,
    'cancelFileTransfer': null,
    'pendingFileTransfers': <Object?>[],
  };

  late WearableConnectivityWatchOS watch;

  /// Host calls in order; `arguments` is the positional argument list.
  late List<MethodCall> calls;
  late Map<String, Object? Function(MethodCall)> answers;

  /// Delivers a native event to the Dart side.
  Future<void> emit(String event, List<Object?> arguments) async {
    await messenger.handlePlatformMessage(
      '$prefix.WatchEventsApi.$event',
      WatchEventsApi.pigeonChannelCodec.encodeMessage(arguments),
      (_) {},
    );
  }

  setUp(() {
    watch = WearableConnectivityWatchOS.forTesting();
    calls = [];
    answers = {};
    for (final method in defaults.keys) {
      messenger.setMockMessageHandler('$prefix.WatchHostApi.$method', (
        data,
      ) async {
        final call = MethodCall(method, hostCodec.decodeMessage(data) ?? []);
        calls.add(call);
        try {
          final answer = answers[method];
          // An answer may return a Future, e.g. to emit events during the call.
          return hostCodec.encodeMessage([
            answer == null
                ? defaults[method]
                : await Future.value(answer(call)),
          ]);
        } on PlatformException catch (e) {
          return hostCodec.encodeMessage([e.code, e.message, e.details]);
        }
      });
    }
  });

  tearDown(() {
    for (final method in defaults.keys) {
      messenger.setMockMessageHandler('$prefix.WatchHostApi.$method', null);
    }
  });

  test('registerWith makes the shared instance the platform', () {
    WearableConnectivityWatchOS.registerWith();
    expect(
      WearableConnectivityPlatform.instance,
      same(WearableConnectivityWatchOS.instance),
    );
  });

  group('activation', () {
    test('activate completes with the native result', () async {
      await watch.activate();
      expect(calls.single.method, 'activate');
    });

    test('activate throws the native activation error', () async {
      answers['activate'] = (_) =>
          throw PlatformException(code: 'activationFailed', message: 'no');
      await expectLater(
        watch.activate(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'activationFailed',
          ),
        ),
      );
    });

    test('events reach a listener subscribed before activate', () async {
      final states = <bool>[];
      watch.reachabilityChanged.listen(states.add);
      await emit('reachabilityChanged', [true]);
      await watch.activate();
      expect(states, [true]);
    });

    test('isSupported, isReachable and activationState', () async {
      answers['isSupported'] = (_) => true;
      answers['isReachable'] = (_) => true;
      answers['activationState'] = (_) => 2;
      expect(await watch.isSupported(), isTrue);
      expect(await watch.isReachable(), isTrue);
      expect(await watch.activationState(), WatchActivationState.activated);
    });

    test('activation state changes are emitted', () async {
      final states = <WatchActivationState>[];
      watch.activationStateChanged.listen(states.add);
      await emit('activationStateChanged', [1]);
      expect(states, [WatchActivationState.inactive]);
    });
  });

  group('devices and paired watch', () {
    PairedWatchMessage paired({bool isPaired = true}) => PairedWatchMessage(
      isPaired: isPaired,
      isWatchAppInstalled: true,
      isComplicationEnabled: false,
    );

    test('devices has one "paired" entry when a watch is paired', () async {
      answers['pairedWatch'] = (_) => paired();
      final devices = await watch.devices();
      expect(devices.single.id, 'paired');
      expect(devices.single.isAppInstalled, isTrue);
      expect(devices.single.name, isNull);
    });

    test('devices is empty without a paired watch', () async {
      answers['pairedWatch'] = (_) => paired(isPaired: false);
      expect(await watch.devices(), isEmpty);
    });

    test('paired watch changes are emitted', () async {
      final watches = <PairedWatch>[];
      watch.pairedWatchChanged.listen(watches.add);
      await emit('pairedWatchChanged', [paired()]);
      expect(watches.single.isWatchAppInstalled, isTrue);
      expect(watches.single.isComplicationEnabled, isFalse);
    });
  });

  group('companion app store', () {
    test('cannot open the store on the watch', () async {
      expect(watch.canOpenAppStoreOnWatch, isFalse);
      await expectLater(
        watch.openAppStoreOnWatch(const WatchDevice(id: 'paired')),
        throwsUnsupportedError,
      );
      expect(calls, isEmpty);
    });
  });

  group('messages', () {
    test('sendMessage sends the message without a reply id', () async {
      await watch.sendMessage({'a': 1});
      expect(calls.single.method, 'sendMessage');
      expect(calls.single.arguments, [
        {'a': 1},
        null,
      ]);
    });

    test(
      'sendMessage throws WatchMessageException when not reachable',
      () async {
        answers['sendMessage'] = (_) =>
            throw PlatformException(code: 'notReachable', message: 'away');
        await expectLater(
          watch.sendMessage({}),
          throwsA(
            isA<WatchMessageException>().having(
              (e) => e.code,
              'code',
              'notReachable',
            ),
          ),
        );
      },
    );

    test('a late send error of sendMessage goes to errors', () async {
      final errors = <WatchConnectivityError>[];
      watch.errors.listen(errors.add);
      await emit('messageError', ['sendFailed', 'lost', null]);
      expect(errors.single.code, 'sendFailed');
      expect(errors.single.transferId, isNull);
    });

    test('sendMessageWithReply completes with the reply', () async {
      answers['sendMessage'] = (call) {
        final id = (call.arguments as List)[1];
        scheduleMicrotask(
          () => emit('messageReply', [
            id,
            {
              'ok': true,
              'nested': {
                'list': [
                  1,
                  {'b': 2},
                ],
              },
            },
          ]),
        );
        return null;
      };
      final reply = await watch.sendMessageWithReply({'q': 1});
      expect(reply, {
        'ok': true,
        'nested': {
          'list': [
            1,
            {'b': 2},
          ],
        },
      });
      expect(reply['nested'], isA<Map<String, dynamic>>());
      expect(
        ((reply['nested'] as Map)['list'] as List)[1],
        isA<Map<String, dynamic>>(),
      );
      expect((calls.single.arguments as List)[0], {'q': 1});
    });

    test('sendMessageWithReply throws at once when not reachable', () async {
      answers['sendMessage'] = (_) =>
          throw PlatformException(code: 'notReachable', message: 'away');
      await expectLater(
        watch.sendMessageWithReply({}),
        throwsA(
          isA<WatchMessageException>().having(
            (e) => e.code,
            'code',
            'notReachable',
          ),
        ),
      );
    });

    test('sendMessageWithReply throws the send error', () async {
      answers['sendMessage'] = (call) {
        final id = (call.arguments as List)[1];
        // Arrives before the method call returns.
        emit('messageError', ['sendFailed', 'lost', id]);
        return null;
      };
      final errors = <WatchConnectivityError>[];
      watch.errors.listen(errors.add);
      await expectLater(
        watch.sendMessageWithReply({}),
        throwsA(
          isA<WatchMessageException>().having(
            (e) => e.code,
            'code',
            'sendFailed',
          ),
        ),
      );
      expect(errors, isEmpty);
    });

    test(
      'sendMessageWithReply times out in Dart and ignores a late reply',
      () async {
        String? id;
        answers['sendMessage'] = (call) {
          id = (call.arguments as List)[1] as String;
          return null;
        };
        await expectLater(
          watch.sendMessageWithReply(
            {},
            timeout: const Duration(milliseconds: 10),
          ),
          throwsA(
            isA<WatchMessageException>().having(
              (e) => e.code,
              'code',
              'timeout',
            ),
          ),
        );
        await emit('messageReply', [id, <String, Object?>{}]);
      },
    );

    test('a send error after the Dart timeout goes to errors', () async {
      String? id;
      answers['sendMessage'] = (call) {
        id = (call.arguments as List)[1] as String;
        return null;
      };
      final errors = <WatchConnectivityError>[];
      watch.errors.listen(errors.add);
      await expectLater(
        watch.sendMessageWithReply(
          {},
          timeout: const Duration(milliseconds: 10),
        ),
        throwsA(isA<WatchMessageException>()),
      );
      await emit('messageError', ['sendFailed', 'late', id]);
      expect(errors.single.code, 'sendFailed');
    });

    test('reply maps a native error to WatchMessageException', () async {
      answers['replyMessage'] = (_) =>
          throw PlatformException(code: 'replyExpired', message: 'gone');
      final messages = <WatchMessage>[];
      watch.messageReceived.listen(messages.add);
      await emit('messageReceived', [<String, Object?>{}, 'r1']);
      await expectLater(
        messages.single.reply!({}),
        throwsA(
          isA<WatchMessageException>().having(
            (e) => e.code,
            'code',
            'replyExpired',
          ),
        ),
      );
    });

    test('null values in free maps pass both ways', () async {
      await watch.sendMessage({'a': null});
      expect(calls.single.arguments, [
        {'a': null},
        null,
      ]);

      final messages = <WatchMessage>[];
      watch.messageReceived.listen(messages.add);
      await emit('messageReceived', [
        {
          'a': null,
          'n': {'b': null},
        },
        null,
      ]);
      expect(messages.single.data, {
        'a': null,
        'n': {'b': null},
      });
      expect(messages.single.data['n'], isA<Map<String, dynamic>>());
    });

    test('a received message without reply id has no reply callback', () async {
      final messages = <WatchMessage>[];
      watch.messageReceived.listen(messages.add);
      await emit('messageReceived', [
        {'a': 1},
        null,
      ]);
      expect(messages.single.data, {'a': 1});
      expect(messages.single.reply, isNull);
    });

    test('replying to a received message sends replyMessage', () async {
      final messages = <WatchMessage>[];
      watch.messageReceived.listen(messages.add);
      await emit('messageReceived', [<String, Object?>{}, 'r1']);
      await messages.single.reply!({'answer': 42});
      expect(calls.single.method, 'replyMessage');
      expect(calls.single.arguments, [
        'r1',
        {'answer': 42},
      ]);
    });
  });

  group('application context', () {
    test('read, update and receive', () async {
      answers['applicationContext'] = (_) => {'mine': 1};
      answers['receivedApplicationContext'] = (_) => {'theirs': 2};
      expect(await watch.applicationContext(), {'mine': 1});
      expect(await watch.receivedApplicationContext(), {'theirs': 2});

      await watch.updateApplicationContext({'mine': 3});
      expect(calls.last.method, 'updateApplicationContext');
      expect(calls.last.arguments, [
        {'mine': 3},
      ]);

      final received = <Map<String, dynamic>>[];
      watch.applicationContextReceived.listen(received.add);
      await emit('applicationContextReceived', [
        {'theirs': 4},
      ]);
      expect(received, [
        {'theirs': 4},
      ]);
    });

    test('an empty native context is an empty map', () async {
      answers['applicationContext'] = (_) => <String, Object?>{};
      expect(await watch.applicationContext(), isEmpty);
    });
  });

  group('user info', () {
    test('transferUserInfo carries the returned id as wc_id', () async {
      final id = await watch.transferUserInfo({'a': 1});
      expect(calls.single.method, 'transferUserInfo');
      expect(calls.single.arguments, [
        {'a': 1, 'wc_id': id},
        false,
      ]);
    });

    test('transferComplicationUserInfo sets the complication flag', () async {
      await watch.transferComplicationUserInfo({'a': 1});
      expect((calls.single.arguments as List)[1], isTrue);
    });

    test('received user info is delivered without wc_id', () async {
      final received = <Map<String, dynamic>>[];
      watch.userInfoReceived.listen(received.add);
      await emit('userInfoReceived', [
        {'a': 1, 'wc_id': 'x'},
      ]);
      expect(received, [
        {'a': 1},
      ]);
    });

    test('pending list, its changes and cancel', () async {
      final transfer = UserInfoTransferMessage(
        userInfo: {'a': 1, 'wc_id': 'u1'},
        isComplication: false,
        isTransferring: true,
      );
      answers['pendingUserInfoTransfers'] = (_) => [transfer];
      final pending = await watch.pendingUserInfoTransfers();
      expect(pending.single.id, 'u1');
      expect(pending.single.userInfo, {'a': 1});
      expect(pending.single.isTransferring, isTrue);

      final changes = <List<WatchUserInfoTransfer>>[];
      watch.pendingUserInfoTransfersChanged.listen(changes.add);
      await emit('pendingUserInfoTransfersChanged', [
        [transfer],
      ]);
      expect(changes.single.single.id, 'u1');

      await watch.cancelUserInfoTransfer('u1');
      expect(calls.last.method, 'cancelUserInfoTransfer');
      expect(calls.last.arguments, ['u1']);
    });

    test(
      'a finished transfer is emitted; a failed one also on errors',
      () async {
        final finished = <WatchUserInfoTransfer>[];
        final errors = <WatchConnectivityError>[];
        watch.userInfoTransferFinished.listen(finished.add);
        watch.errors.listen(errors.add);
        UserInfoTransferMessage transfer({String? error}) =>
            UserInfoTransferMessage(
              userInfo: {'wc_id': 'u1'},
              isComplication: false,
              isTransferring: false,
              error: error,
            );
        await emit('userInfoTransferFinished', [transfer()]);
        await emit('userInfoTransferFinished', [transfer(error: 'lost')]);

        expect(finished.map((t) => t.error), [null, 'lost']);
        expect(errors.single.transferId, 'u1');
        expect(errors.single.code, 'userInfoTransferFailed');
      },
    );

    test('remainingComplicationUserInfoTransfers', () async {
      answers['remainingComplicationUserInfoTransfers'] = (_) => 7;
      expect(await watch.remainingComplicationUserInfoTransfers(), 7);
    });
  });

  group('target device', () {
    const paired = WatchDevice(id: 'paired');
    const other = WatchDevice(id: 'node-1');

    test('the paired watch is accepted', () async {
      answers['sendMessage'] = (call) {
        // Answer the reply-expecting send at once.
        final id = (call.arguments as List)[1];
        if (id != null) {
          scheduleMicrotask(
            () => emit('messageReply', [id, <String, Object?>{}]),
          );
        }
        return null;
      };
      await watch.sendMessage({}, device: paired);
      await watch.sendMessageWithReply({}, device: paired);
      await watch.transferUserInfo({}, device: paired);
      await watch.transferFile(File('/tmp/a'), device: paired);
      expect(calls.map((c) => c.method), [
        'sendMessage',
        'sendMessage',
        'transferUserInfo',
        'transferFile',
      ]);
    });

    test('another device throws notReachable without a native call', () async {
      final notReachable = throwsA(
        isA<WatchMessageException>().having(
          (e) => e.code,
          'code',
          'notReachable',
        ),
      );
      await expectLater(watch.sendMessage({}, device: other), notReachable);
      await expectLater(
        watch.sendMessageWithReply({}, device: other),
        notReachable,
      );
      await expectLater(
        watch.transferUserInfo({}, device: other),
        notReachable,
      );
      await expectLater(
        watch.transferFile(File('/tmp/a'), device: other),
        notReachable,
      );
      expect(calls, isEmpty);
    });
  });

  group('files', () {
    test('transferFile sends path and metadata with wc_id', () async {
      final id = await watch.transferFile(
        File('/tmp/a.bin'),
        metadata: {'k': 'v'},
      );
      expect(calls.single.method, 'transferFile');
      expect(calls.single.arguments, [
        '/tmp/a.bin',
        {'k': 'v', 'wc_id': id},
      ]);
    });

    test('transfer ids are unique', () async {
      final a = await watch.transferFile(File('/tmp/a'));
      final b = await watch.transferFile(File('/tmp/a'));
      expect(a, isNot(b));
    });

    test('cancelFileTransfer', () async {
      await watch.cancelFileTransfer('f1');
      expect(calls.single.method, 'cancelFileTransfer');
      expect(calls.single.arguments, ['f1']);
    });

    test('progress, completed, failed and cancelled events', () async {
      final events = <WatchFileTransferEvent>[];
      watch.fileTransferEvents.listen(events.add);
      await emit('fileTransfer', [
        'f1',
        TransferStateMessage.inProgress,
        0.25,
        null,
      ]);
      await emit('fileTransfer', [
        'f1',
        TransferStateMessage.completed,
        null,
        null,
      ]);
      await emit('fileTransfer', [
        'f2',
        TransferStateMessage.failed,
        null,
        'disk',
      ]);
      await emit('fileTransfer', [
        'f3',
        TransferStateMessage.cancelled,
        null,
        null,
      ]);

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

    group('confirmation', () {
      late List<WatchFileTransferEvent> events;
      setUp(() => watch.fileTransferEvents.listen((events = []).add));

      Future<void> state(String id, TransferStateMessage s) =>
          emit('fileTransfer', [id, s, null, null]);
      Future<void> ack(String id) => emit('fileTransferConfirmed', [id]);
      List<(WatchTransferState, bool)> seen() => [
        for (final e in events) (e.state, e.confirmed),
      ];

      test('ack after completed adds one confirmed completed event', () async {
        final id = await watch.transferFile(File('/tmp/a'));
        await state(id, TransferStateMessage.completed);
        await ack(id);
        await ack(id);
        expect(seen(), [
          (WatchTransferState.completed, false),
          (WatchTransferState.completed, true),
        ]);
      });

      test('ack while in progress is carried by completed', () async {
        final id = await watch.transferFile(File('/tmp/a'));
        await state(id, TransferStateMessage.inProgress);
        await ack(id);
        await state(id, TransferStateMessage.completed);
        await ack(id);
        expect(seen(), [
          (WatchTransferState.inProgress, false),
          (WatchTransferState.completed, true),
        ]);
      });

      test('ack while transferFile is still running', () async {
        answers['transferFile'] = (call) async {
          final id = (call.arguments[1] as Map)['wc_id'] as String;
          await ack(id);
          await ack(id);
          return null;
        };
        final id = await watch.transferFile(File('/tmp/a'));
        await state(id, TransferStateMessage.completed);
        expect(seen(), [(WatchTransferState.completed, true)]);
      });

      test('ack before any event', () async {
        final id = await watch.transferFile(File('/tmp/a'));
        await ack(id);
        await state(id, TransferStateMessage.completed);
        expect(seen(), [(WatchTransferState.completed, true)]);
      });

      test(
        'ack after failed or cancelled, or for an unknown id, is ignored',
        () async {
          final failed = await watch.transferFile(File('/tmp/a'));
          final cancelled = await watch.transferFile(File('/tmp/a'));
          await state(failed, TransferStateMessage.failed);
          await state(cancelled, TransferStateMessage.cancelled);
          await ack(failed);
          await ack(cancelled);
          await ack('unknown');
          await state('unknown', TransferStateMessage.completed);
          expect(seen(), [
            (WatchTransferState.failed, false),
            (WatchTransferState.cancelled, false),
            (WatchTransferState.completed, false),
          ]);
        },
      );

      test('a transferFile that throws forgets its id', () async {
        String? id;
        answers['transferFile'] = (call) {
          id = (call.arguments[1] as Map)['wc_id'] as String;
          throw PlatformException(code: 'badArguments');
        };
        await expectLater(
          watch.transferFile(File('/tmp/a')),
          throwsA(isA<PlatformException>()),
        );
        await ack(id!);
        await state(id!, TransferStateMessage.completed);
        expect(seen(), [(WatchTransferState.completed, false)]);
      });
    });

    test('pending list and its changes', () async {
      final transfer = FileTransferMessage(
        path: '/tmp/a.bin',
        metadata: {'k': 'v', 'wc_id': 'f1'},
        isTransferring: true,
        progress: 0.5,
      );
      answers['pendingFileTransfers'] = (_) => [transfer];
      final pending = await watch.pendingFileTransfers();
      expect(pending.single.id, 'f1');
      expect(pending.single.metadata, {'k': 'v'});
      expect(pending.single.file.path, '/tmp/a.bin');
      expect(pending.single.progress, 0.5);

      final changes = <List<WatchFileTransfer>>[];
      watch.pendingFileTransfersChanged.listen(changes.add);
      await emit('pendingFileTransfersChanged', [<Object?>[]]);
      expect(changes.single, isEmpty);
    });

    test('a received file keeps wo_type and drops wc_id', () async {
      final files = <ReceivedWatchFile>[];
      watch.fileReceived.listen(files.add);
      await emit('fileReceived', [
        '/tmp/in.pb',
        {'wo_type': 'fixture.Demo', 'wc_id': 'x'},
      ]);
      expect(files.single.file.path, '/tmp/in.pb');
      expect(files.single.metadata, {'wo_type': 'fixture.Demo'});
    });

    test('a file that could not be stored goes to errors', () async {
      final errors = <WatchConnectivityError>[];
      watch.errors.listen(errors.add);
      await emit('error', ['fileStoreFailed', 'full', null]);
      expect(errors.single.code, 'fileStoreFailed');
    });
  });
}
