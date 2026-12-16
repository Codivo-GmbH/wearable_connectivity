import 'dart:io';

import 'package:path/path.dart' as p;

/// swift-protobuf release the tools are built from. Must equal the lower bound
/// in the repo root `Package.swift`, so generated Swift matches the runtime.
const swiftProtobufVersion = '1.43.0';

class Tools {
  final String protoc;
  final String protocGenSwift;
  const Tools(this.protoc, this.protocGenSwift);
}

Future<Tools>? _tools;

/// Builds `protoc` and `protoc-gen-swift` from swift-protobuf once per version
/// (about a minute) and caches them outside the project, so `flutter clean`
/// and further checkouts reuse them. Only Xcode (`swift`) is required.
Future<Tools> ensureTools(void Function(String) log) =>
    // A failed build is not memoized, so `build_runner watch` can retry.
    _tools ??= _ensureTools(log).catchError((Object e) {
      _tools = null;
      throw e;
    });

Directory get _cacheDir => Directory(
  p.join(
    Platform.environment['HOME']!,
    'Library/Caches/watch_object_builder/swift-protobuf-$swiftProtobufVersion',
  ),
);

Future<Tools> _ensureTools(void Function(String) log) async {
  if (!Platform.isMacOS) {
    throw UnsupportedError(
      'watch_object_builder generates Swift and needs macOS with Xcode.',
    );
  }
  final bin = p.join(_cacheDir.path, 'bin');
  final tools = Tools(p.join(bin, 'protoc'), p.join(bin, 'protoc-gen-swift'));
  if (File(tools.protoc).existsSync() &&
      File(tools.protocGenSwift).existsSync()) {
    return tools;
  }

  log(
    'Building protoc and protoc-gen-swift $swiftProtobufVersion '
    'from source (first run only, about a minute)...',
  );
  final src = Directory(p.join(_cacheDir.path, 'src'))
    ..createSync(recursive: true);
  Directory(p.join(src.path, 'Sources/Dummy')).createSync(recursive: true);
  File(
    p.join(src.path, 'Sources/Dummy/dummy.swift'),
  ).writeAsStringSync('public let dummy = 0\n');
  File(p.join(src.path, 'Package.swift')).writeAsStringSync('''
// swift-tools-version:6.2
import PackageDescription
let package = Package(
  name: "WatchObjectBuilderTools",
  dependencies: [.package(url: "https://github.com/apple/swift-protobuf.git", exact: "$swiftProtobufVersion")],
  targets: [.target(name: "Dummy", path: "Sources/Dummy")]
)
''');
  Directory(bin).createSync(recursive: true);
  for (final product in ['protoc', 'protoc-gen-swift']) {
    await _run('swift', [
      'build',
      '-c',
      'release',
      '--product',
      product,
    ], workingDirectory: src.path);
    // Copy then rename, so a concurrent run never sees a half-written binary.
    final tmp = p.join(bin, '$product.$pid.tmp');
    File(p.join(src.path, '.build/release', product)).copySync(tmp);
    File(tmp).renameSync(p.join(bin, product));
  }
  // Only bin/ is needed; the SwiftPM build tree is about 500 MB.
  src.deleteSync(recursive: true);
  return tools;
}

Future<void> _run(
  String executable,
  List<String> args, {
  String? workingDirectory,
}) async {
  final ProcessResult result;
  try {
    result = await Process.run(
      executable,
      args,
      workingDirectory: workingDirectory,
    );
  } on ProcessException catch (e) {
    throw StateError('Could not start `$executable` (Xcode installed?): $e');
  }
  if (result.exitCode != 0) {
    throw StateError(
      '`$executable ${args.join(' ')}` failed '
      '(exit ${result.exitCode}):\n${result.stdout}\n${result.stderr}',
    );
  }
}

/// Runs protoc for one .proto: Swift via protoc-gen-swift into [swiftOut],
/// plus a descriptor set at [descriptorSet] for the in-process Dart generator.
Future<void> runProtoc(
  Tools tools, {
  required String includeDir,
  required String proto,
  required String swiftOut,
  required String descriptorSet,
}) => _run(
  tools.protoc,
  protocArgs(
    tools,
    includeDir: includeDir,
    proto: proto,
    swiftOut: swiftOut,
    descriptorSet: descriptorSet,
  ),
);

List<String> protocArgs(
  Tools tools, {
  required String includeDir,
  required String proto,
  required String swiftOut,
  required String descriptorSet,
}) => [
  '--plugin=protoc-gen-swift=${tools.protocGenSwift}',
  '--swift_out=$swiftOut',
  '--descriptor_set_out=$descriptorSet',
  '--include_source_info',
  '--proto_path=$includeDir',
  proto,
];
