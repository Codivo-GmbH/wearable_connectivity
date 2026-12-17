import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wearable_connectivity_platform_interface/wearable_connectivity_platform_interface.dart';
import 'package:wearable_connectivity_wearos/src/messages.g.dart';
import 'package:wearable_connectivity_wearos/wearable_connectivity_wearos.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const prefix = 'dev.flutter.pigeon.wearable_connectivity_wearos';
  const hostCodec = WearHostApi.pigeonChannelCodec;

  WearNodeMessage node(String id, {bool? isAppInstalled}) => WearNodeMessage(
    id: id,
    displayName: 'Node $id',
    isNearby: true,
    isAppInstalled: isAppInstalled,
  );

  /// The native side's answer to each host call unless a test sets one.
  final defaults = <String, Object?>{
    'isSupported': false,
    'activate': null,
    'isReachable': false,
    'devices': <Object?>[],
    'sendMessage': null,
    'sendMessageWithReply': <String, Object?>{},
    'replyMessage': null,
    'applicationContext': <String, Object?>{},
    'receivedApplicationContext': <String, Object?>{},
    'updateApplicationContext': null,
    'transferUserInfo': 'u1',
    'transferFile': 'f1',
    'cancelFileTransfer': null,
    'connectedNodes': <Object?>[],
    'localNode': node('local'),
    'addLocalCapability': null,
    'removeLocalCapability': null,
    'capableNodes': <Object?>[],
    'watchCapability': null,
    'putDataItem': null,
    'dataItems': <Object?>[],
    'deleteDataItems': 0,
    'setReceiveDirectory': null,
    'startRemoteActivity': null,
    'openAppStoreOnWatch': null,
  };

  late WearableConnectivityWearOS wear;

  /// Host calls in order; `arguments` is the positional argument list.
  late List<MethodCall> calls;
  late Map<String, Object? Function(MethodCall)> answers;

  /// Delivers a native event to the Dart side.
  Future<void> emit(String event, List<Object?> arguments) async {
    await messenger.handlePlatformMessage(
      '$prefix.WearEventsApi.$event',
      WearEventsApi.pigeonChannelCodec.encodeMessage(arguments),
      (_) {},
    );
  }

  Matcher throwsMessageException(String code) =>
      throwsA(isA<WatchMessageException>().having((e) => e.code, 'code', code));

  setUp(() {
    wear = WearableConnectivityWearOS.forTesting();
    calls = [];
    answers = {};
    for (final method in defaults.keys) {
      messenger.setMockMessageHandler('$prefix.WearHostApi.$method', (
        data,
      ) async {
        final call = MethodCall(method, hostCodec.decodeMessage(data) ?? []);
        calls.add(call);
        try {
          final answer = answers[method];
          return hostCodec.encodeMessage([
            answer == null ? defaults[method] : answer(call),
          ]);
        } on PlatformException catch (e) {
          return hostCodec.encodeMessage([e.code, e.message, e.details]);
        }
      });
    }
  });

  tearDown(() {
    for (final method in defaults.keys) {
      messenger.setMockMessageHandler('$prefix.WearHostApi.$method', null);
    }
  });

  test('registerWith makes the shared instance the platform', () {
    WearableConnectivityWearOS.registerWith();
    expect(
      WearableConnectivityPlatform.instance,
      same(WearableConnectivityWearOS.instance),
    );
  });

  group('session', () {
    test('isSupported, activate and isReachable', () async {
      answers['isSupported'] = (_) => true;
      answers['isReachable'] = (_) => true;
      expect(await wear.isSupported(), isTrue);
      await wear.activate();
      expect(await wear.isReachable(), isTrue);
      expect(calls.map((c) => c.method), [
        'isSupported',
        'activate',
        'isReachable',
      ]);
    });

    test('activate rethrows other native errors', () async {
      answers['activate'] = (_) =>
          throw PlatformException(code: 'API_UNAVAILABLE', message: 'no');
      await expectLater(
        wear.activate(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'API_UNAVAILABLE',
          ),
        ),
      );
    });

    test('invalidArgument becomes ArgumentError on any call', () async {
      answers['putDataItem'] = (_) =>
          throw PlatformException(code: 'invalidArgument', message: 'bad');
      await expectLater(
        wear.putDataItem('/x', {}),
        throwsA(
          isA<ArgumentError>().having((e) => e.message, 'message', 'bad'),
        ),
      );
    });

    test('reachability changes are emitted', () async {
      final states = <bool>[];
      wear.reachabilityChanged.listen(states.add);
      await emit('reachabilityChanged', [true]);
      expect(states, [true]);
    });

    test('devices maps nodes', () async {
      answers['devices'] = (_) => [node('n1', isAppInstalled: true)];
      final device = (await wear.devices()).single;
      expect(device.id, 'n1');
      expect(device.name, 'Node n1');
      expect(device.isAppInstalled, isTrue);
    });
  });

  group('companion app store', () {
    test('openAppStoreOnWatch sends the node id', () async {
      expect(wear.canOpenAppStoreOnWatch, isTrue);
      await wear.openAppStoreOnWatch(const WatchDevice(id: 'node-1'));
      expect(calls.single.method, 'openAppStoreOnWatch');
      expect(calls.single.arguments, ['node-1']);
    });

    test('startRemoteActivity sends the node id and the uri', () async {
      await wear.startRemoteActivity(
        'node-1',
        Uri.parse('market://details?id=com.example.app'),
      );
      expect(calls.single.method, 'startRemoteActivity');
      expect(calls.single.arguments, [
        'node-1',
        'market://details?id=com.example.app',
      ]);
    });

    test('both map errors to WatchMessageException', () async {
      for (final code in ['notReachable', 'timeout', 'remoteActivityFailed']) {
        Never fail(_) => throw PlatformException(code: code, message: 'no');
        answers['openAppStoreOnWatch'] = fail;
        answers['startRemoteActivity'] = fail;
        await expectLater(
          wear.openAppStoreOnWatch(const WatchDevice(id: 'n')),
          throwsMessageException(code),
        );
        await expectLater(
          wear.startRemoteActivity('n', Uri.parse('https://example.com')),
          throwsMessageException(code),
        );
      }
    });
  });

  group('messages', () {
    test('sendMessage passes the map through', () async {
      await wear.sendMessage({'a': 1});
      expect(calls.single.method, 'sendMessage');
      expect(calls.single.arguments, [
        {'a': 1},
        null,
      ]);
    });

    test('a device is sent as its node id on every send', () async {
      const watch = WatchDevice(id: 'node-1');
      await wear.sendMessage({}, device: watch);
      await wear.sendMessageWithReply({}, device: watch);
      await wear.transferUserInfo({}, device: watch);
      await wear.transferFile(File('/tmp/a.bin'), device: watch);
      expect(calls.map((c) => (c.arguments as List).last), [
        'node-1',
        'node-1',
        'node-1',
        'node-1',
      ]);
    });

    test('sendMessage maps errors', () async {
      answers['sendMessage'] = (_) =>
          throw PlatformException(code: 'notReachable', message: 'away');
      await expectLater(
        wear.sendMessage({}),
        throwsMessageException('notReachable'),
      );

      answers['sendMessage'] = (_) =>
          throw PlatformException(code: 'invalidArgument', message: 'bad');
      await expectLater(wear.sendMessage({}), throwsArgumentError);
    });

    test('transfers map notReachable', () async {
      answers['transferUserInfo'] = (_) =>
          throw PlatformException(code: 'notReachable', message: 'none');
      answers['transferFile'] = (_) =>
          throw PlatformException(code: 'notReachable', message: 'none');
      await expectLater(
        wear.transferUserInfo({}),
        throwsMessageException('notReachable'),
      );
      await expectLater(
        wear.transferFile(File('/tmp/a.bin')),
        throwsMessageException('notReachable'),
      );
    });

    test(
      'sendMessageWithReply sends timeoutMs and deep-converts the reply',
      () async {
        answers['sendMessageWithReply'] = (_) => {
          'ok': true,
          'nested': {
            'list': [
              1,
              {'b': 2},
            ],
          },
        };
        final reply = await wear.sendMessageWithReply({
          'q': 1,
        }, timeout: const Duration(seconds: 3));
        expect(calls.single.arguments, [
          {'q': 1},
          3000,
          null,
        ]);
        expect(reply['nested'], isA<Map<String, dynamic>>());
        expect(
          ((reply['nested'] as Map)['list'] as List)[1],
          isA<Map<String, dynamic>>(),
        );
      },
    );

    test('sendMessageWithReply maps timeout and Play Services codes', () async {
      answers['sendMessageWithReply'] = (_) =>
          throw PlatformException(code: 'timeout', message: 'late');
      await expectLater(
        wear.sendMessageWithReply({}),
        throwsMessageException('timeout'),
      );

      answers['sendMessageWithReply'] = (_) =>
          throw PlatformException(code: 'TARGET_NODE_NOT_CONNECTED');
      await expectLater(
        wear.sendMessageWithReply({}),
        throwsMessageException('TARGET_NODE_NOT_CONNECTED'),
      );
    });

    test('a received message without reply id has no reply callback', () async {
      final messages = <WatchMessage>[];
      wear.messageReceived.listen(messages.add);
      await emit('messageReceived', [
        {'a': 1, 'wc_node': 'n1'},
        null,
      ]);
      expect(messages.single.data, {'a': 1, 'wc_node': 'n1'});
      expect(messages.single.reply, isNull);
    });

    test('replying sends replyMessage with the reply id', () async {
      final messages = <WatchMessage>[];
      wear.messageReceived.listen(messages.add);
      await emit('messageReceived', [<String, Object?>{}, 'r1']);
      await messages.single.reply!({'answer': 42});
      expect(calls.single.method, 'replyMessage');
      expect(calls.single.arguments, [
        'r1',
        {'answer': 42},
      ]);
    });

    test('reply maps a native error to WatchMessageException', () async {
      answers['replyMessage'] = (_) =>
          throw PlatformException(code: 'notReachable');
      final messages = <WatchMessage>[];
      wear.messageReceived.listen(messages.add);
      await emit('messageReceived', [<String, Object?>{}, 'r1']);
      await expectLater(
        messages.single.reply!({}),
        throwsMessageException('notReachable'),
      );
    });
  });

  group('application context and user info', () {
    test('read, update and receive context', () async {
      answers['applicationContext'] = (_) => {'mine': 1};
      answers['receivedApplicationContext'] = (_) => {'theirs': 2};
      expect(await wear.applicationContext(), {'mine': 1});
      expect(await wear.receivedApplicationContext(), {'theirs': 2});

      await wear.updateApplicationContext({'mine': 3});
      expect(calls.last.method, 'updateApplicationContext');
      expect(calls.last.arguments, [
        {'mine': 3},
      ]);

      final received = <Map<String, dynamic>>[];
      wear.applicationContextReceived.listen(received.add);
      await emit('applicationContextReceived', [
        {'theirs': 4},
      ]);
      expect(received, [
        {'theirs': 4},
      ]);
    });

    test(
      'transferUserInfo returns the native id; received is emitted',
      () async {
        expect(await wear.transferUserInfo({'a': 1}), 'u1');
        expect(calls.single.arguments, [
          {'a': 1},
          null,
        ]);

        final received = <Map<String, dynamic>>[];
        wear.userInfoReceived.listen(received.add);
        await emit('userInfoReceived', [
          {'a': 1},
        ]);
        expect(received, [
          {'a': 1},
        ]);
      },
    );
  });

  group('files', () {
    test('transferFile sends path, metadata and no storage', () async {
      final id = await wear.transferFile(
        File('/tmp/a.bin'),
        metadata: {'k': 'v'},
      );
      expect(id, 'f1');
      expect(calls.single.arguments, [
        '/tmp/a.bin',
        {'k': 'v'},
        null,
        null,
      ]);
    });

    test('transferFile with storage', () async {
      await wear.transferFile(
        File('/tmp/a.bin'),
        storage: const WearFileStorage(
          relativePath: 'App/Logs',
          fileName: 'a.bin',
        ),
      );
      final storage =
          (calls.single.arguments as List)[2] as WearFileStorageMessage;
      expect(storage.relativePath, 'App/Logs');
      expect(storage.fileName, 'a.bin');
    });

    test('cancelFileTransfer', () async {
      await wear.cancelFileTransfer('f1');
      expect(calls.single.method, 'cancelFileTransfer');
      expect(calls.single.arguments, ['f1']);
    });

    test('transfer events map every state', () async {
      final events = <WatchFileTransferEvent>[];
      wear.fileTransferEvents.listen(events.add);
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
      expect(events.map((e) => e.state), WatchTransferState.values);
      expect(events[2].id, 'f2');
      expect(events[2].error, 'disk');
      expect(events.map((e) => e.confirmed), [false, true, false, false]);
    });

    test('received and stored files', () async {
      final files = <ReceivedWatchFile>[];
      final stored = <StoredWearFile>[];
      wear.fileReceived.listen(files.add);
      wear.storedFileReceived.listen(stored.add);
      await emit('fileReceived', [
        '/tmp/in.bin',
        {'k': 'v'},
      ]);
      await emit('storedFileReceived', [
        'content://media/1',
        {'k': 'w'},
      ]);
      expect(files.single.file.path, '/tmp/in.bin');
      expect(files.single.metadata, {'k': 'v'});
      expect(stored.single.uri, Uri.parse('content://media/1'));
      expect(stored.single.metadata, {'k': 'w'});
    });

    test('setReceiveDirectory sends the absolute path', () async {
      await wear.setReceiveDirectory(Directory('/tmp/in'));
      expect(calls.single.arguments, ['/tmp/in']);
    });

    test('errors are emitted', () async {
      final errors = <WatchConnectivityError>[];
      wear.errors.listen(errors.add);
      await emit('error', ['fileStoreFailed', 'full', 'f1']);
      expect(errors.single.code, 'fileStoreFailed');
      expect(errors.single.message, 'full');
      expect(errors.single.transferId, 'f1');
    });
  });

  group('Wear OS only', () {
    test('connectedNodes, localNode and capableNodes', () async {
      answers['connectedNodes'] = (_) => [node('n1')];
      answers['capableNodes'] = (_) => [node('n2')];
      final connected = (await wear.connectedNodes()).single;
      expect(connected.id, 'n1');
      expect(connected.displayName, 'Node n1');
      expect(connected.isNearby, isTrue);
      expect((await wear.localNode()).id, 'local');
      expect((await wear.capableNodes('cap')).single.id, 'n2');
      expect(calls.last.arguments, ['cap']);
    });

    test('capabilities', () async {
      await wear.addLocalCapability('a');
      await wear.removeLocalCapability('b');
      await wear.watchCapability('c');
      expect(calls.map((c) => [c.method, ...c.arguments as List]), [
        ['addLocalCapability', 'a'],
        ['removeLocalCapability', 'b'],
        ['watchCapability', 'c'],
      ]);

      final changes = <WearCapabilityChange>[];
      wear.capabilityChanged.listen(changes.add);
      await emit('capabilityChanged', [
        'c',
        [node('n1')],
      ]);
      expect(changes.single.name, 'c');
      expect(changes.single.nodes.single.id, 'n1');
    });

    test('data items', () async {
      await wear.putDataItem('/p', {'a': 1});
      expect(calls.single.arguments, [
        '/p',
        {'a': 1},
      ]);

      answers['dataItems'] = (_) => [
        WearDataItemMessage(
          nodeId: 'n1',
          path: '/p',
          data: {
            'n': {'b': 2},
          },
        ),
      ];
      final item = (await wear.dataItems('/p')).single;
      expect(item.nodeId, 'n1');
      expect(item.path, '/p');
      expect(item.data['n'], isA<Map<String, dynamic>>());

      answers['deleteDataItems'] = (_) => 3;
      expect(await wear.deleteDataItems('/p'), 3);
      expect(calls.last.arguments, ['/p']);
    });

    test('data changes and deletions are emitted', () async {
      final changes = <WearDataItemChange>[];
      wear.dataChanged.listen(changes.add);
      await emit('dataChanged', [
        'n1',
        '/p',
        {'a': 1},
        false,
      ]);
      await emit('dataChanged', ['n1', '/p', null, true]);
      expect(changes[0].data, {'a': 1});
      expect(changes[0].deleted, isFalse);
      expect(changes[1].data, isNull);
      expect(changes[1].deleted, isTrue);
      expect(changes[1].nodeId, 'n1');
      expect(changes[1].path, '/p');
    });
  });
}
