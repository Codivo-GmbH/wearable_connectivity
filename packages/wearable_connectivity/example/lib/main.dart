import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
// shortcut: deprecated since Flutter 3.50 in favour of package:material_ui,
// kept while the example still runs on 3.47; switch once the bound moves.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:wearable_connectivity/wearable_connectivity.dart';
import 'package:wearable_connectivity_watchos/wearable_connectivity_watchos.dart';
import 'package:wearable_connectivity_wearos/wearable_connectivity_wearos.dart';

import 'proto/greeting.pb.dart';

void main() => runApp(const MaterialApp(home: ExamplePage()));

/// Every button and every event writes one `[example]` log line, so a run on
/// a device can be checked from the console. On Android the same app runs on
/// the phone and on the Wear OS watch.
class ExamplePage extends StatefulWidget {
  const ExamplePage({super.key});

  @override
  State<ExamplePage> createState() => _ExamplePageState();
}

class _ExamplePageState extends State<ExamplePage> {
  static const connectivity = WearableConnectivity();
  final watch = WearableConnectivityWatchOS.instance;
  final wear = WearableConnectivityWearOS.instance;
  final log = <String>[];
  final subscriptions = <StreamSubscription<Object?>>[];
  bool replyToMessages = true;
  int objectCount = 0;
  String? lastUserInfoId;
  String? lastFileId;

  @override
  void initState() {
    super.initState();
    // Subscribe before activate(): queued transfers arrive right after it.
    void on<T>(Stream<T> stream, String name) => subscriptions.add(
      stream.listen(
        (e) => write('$name: $e'),
        onError: (Object e) => write('$name error: $e'),
      ),
    );
    on(connectivity.reachabilityChanged, 'reachabilityChanged');
    on(connectivity.applicationContextReceived, 'applicationContextReceived');
    on(connectivity.userInfoReceived, 'userInfoReceived');
    on(connectivity.fileTransferEvents, 'fileTransferEvent');
    on(connectivity.fileReceived, 'fileReceived');
    on(connectivity.objectReceived(Greeting.new), 'objectReceived');
    on(connectivity.errors, 'errors');
    if (Platform.isIOS) {
      on(watch.activationStateChanged, 'activationStateChanged');
      on(watch.pairedWatchChanged, 'pairedWatchChanged');
      on(
        watch.pendingUserInfoTransfersChanged,
        'pendingUserInfoTransfersChanged',
      );
      on(watch.userInfoTransferFinished, 'userInfoTransferFinished');
      on(watch.pendingFileTransfersChanged, 'pendingFileTransfersChanged');
    }
    if (Platform.isAndroid) {
      on(wear.storedFileReceived, 'storedFileReceived');
      on(wear.capabilityChanged, 'capabilityChanged');
      on(wear.dataChanged, 'dataChanged');
    }
    subscriptions.add(connectivity.messageReceived.listen(onMessage));
    run('activate', connectivity.activate);
  }

  @override
  void dispose() {
    for (final subscription in subscriptions) {
      subscription.cancel();
    }
    super.dispose();
  }

  void write(String line) {
    // Release builds log `print` only through os_log; stdout reaches
    // `devicectl --console`.
    if (kDebugMode) {
      debugPrint('[example] $line');
    } else {
      stdout.writeln('[example] $line');
    }
    if (mounted) setState(() => log.insert(0, line));
  }

  Future<void> run(String name, Future<Object?> Function() action) async {
    try {
      final result = await action();
      write('$name -> ${result ?? 'done'}');
    } catch (e) {
      write('$name failed: $e');
    }
  }

  Future<void> onMessage(WatchMessage message) async {
    write(
      'messageReceived: ${message.data} expectsReply: ${message.expectsReply}',
    );
    if (message.reply case final reply? when replyToMessages) {
      // Lets the sender test its reply timeout.
      final delay = message.data['delayReply'] == true ? 3 : 0;
      await Future<void>.delayed(Duration(seconds: delay));
      await run('reply after $delay s', () => reply({'echo': message.data}));
    }
  }

  Future<File> sampleFile(int bytes) {
    final random = Random();
    final data = Uint8List(bytes);
    for (var i = 0; i < bytes; i++) {
      data[i] = random.nextInt(256);
    }
    return File(
      '${Directory.systemTemp.path}/sample_${DateTime.now().millisecondsSinceEpoch}.bin',
    ).writeAsBytes(data);
  }

  String now() => DateTime.now().toIso8601String().substring(11, 19);

  /// The first watch with the app, as an explicit send target.
  Future<WatchDevice> deviceWithApp() async =>
      (await connectivity.devices()).firstWhere(
        (d) => d.isAppInstalled != false,
        orElse: () => throw StateError('No device with the app'),
      );

  @override
  Widget build(BuildContext context) {
    final actions = <String, Future<Object?> Function()>{
      'activate': connectivity.activate,
      'isSupported': connectivity.isSupported,
      'isReachable': connectivity.isReachable,
      'devices': connectivity.devices,
      // The example's id is not in the Play Store: a "not found" page on the
      // watch is the expected result.
      if (connectivity.canOpenAppStoreOnWatch)
        'openAppStoreOnWatch (first device without app)': () async =>
            connectivity.openAppStoreOnWatch(
              (await connectivity.devices()).firstWhere(
                (d) => d.isAppInstalled == false,
              ),
            ),
      if (Platform.isIOS) ...{
        'activationState': watch.activationState,
        'pairedWatch': watch.pairedWatch,
      },
      if (Platform.isAndroid) ...{
        'localNode': wear.localNode,
        'connectedNodes': wear.connectedNodes,
      },
      'sendMessage': () => connectivity.sendMessage({'text': 'phone ${now()}'}),
      'sendMessage to device with app': () async => connectivity.sendMessage({
        'text': 'phone ${now()}',
      }, device: await deviceWithApp()),
      'sendMessageWithReply': () =>
          connectivity.sendMessageWithReply({'text': 'phone ${now()}'}),
      'sendMessageWithReply 1s': () => connectivity.sendMessageWithReply({
        'text': 'phone ${now()}',
        'delayReply': true,
      }, timeout: const Duration(seconds: 1)),
      'updateApplicationContext': () =>
          connectivity.updateApplicationContext({'text': 'phone ${now()}'}),
      'applicationContext': connectivity.applicationContext,
      'receivedApplicationContext': connectivity.receivedApplicationContext,
      'transferUserInfo': () async => lastUserInfoId = await connectivity
          .transferUserInfo({'text': 'phone ${now()}'}),
      if (Platform.isIOS) ...{
        'pendingUserInfoTransfers': watch.pendingUserInfoTransfers,
        'cancelUserInfoTransfer': () =>
            watch.cancelUserInfoTransfer(lastUserInfoId ?? ''),
        'transferComplicationUserInfo': () =>
            watch.transferComplicationUserInfo({'text': 'phone ${now()}'}),
        'remainingComplicationUserInfoTransfers':
            watch.remainingComplicationUserInfoTransfers,
      },
      'transferFile 5 MB': () async =>
          lastFileId = await connectivity.transferFile(
            await sampleFile(5 << 20),
            metadata: {'name': 'sample'},
          ),
      'transferFile 1 MB to device with app': () async =>
          lastFileId = await connectivity.transferFile(
            await sampleFile(1 << 20),
            metadata: {'name': 'sample'},
            device: await deviceWithApp(),
          ),
      'transferFile missing': () async =>
          lastFileId = await connectivity.transferFile(
            File('${Directory.systemTemp.path}/does_not_exist.bin'),
          ),
      'cancelFileTransfer': () =>
          connectivity.cancelFileTransfer(lastFileId ?? ''),
      if (Platform.isIOS) 'pendingFileTransfers': watch.pendingFileTransfers,
      if (Platform.isAndroid)
        'transferFile to Downloads': () async =>
            lastFileId = await wear.transferFile(
              await sampleFile(1 << 20),
              metadata: {'name': 'sample'},
              storage: const WearFileStorage(
                relativePath: 'wearable_connectivity',
                fileName: 'sample.bin',
              ),
            ),
      'transferObject': () => connectivity.transferObject(
        Greeting(text: 'Hello watch', sender: 'phone', count: ++objectCount),
      ),
    };

    return Scaffold(
      appBar: AppBar(title: const Text('wearable_connectivity')),
      body: Column(
        children: [
          SwitchListTile(
            title: const Text('Reply to watch messages'),
            value: replyToMessages,
            onChanged: (value) => setState(() => replyToMessages = value),
          ),
          Expanded(
            flex: 3,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final MapEntry(:key, :value) in actions.entries)
                    OutlinedButton(
                      onPressed: () => run(key, value),
                      child: Text(key),
                    ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            flex: 2,
            child: ListView.builder(
              padding: const EdgeInsets.all(8),
              itemCount: log.length,
              itemBuilder: (_, i) =>
                  Text(log[i], style: const TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }
}
