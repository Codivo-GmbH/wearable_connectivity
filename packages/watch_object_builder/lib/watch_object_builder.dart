import 'dart:async';
import 'dart:io';

import 'package:build/build.dart';
import 'package:path/path.dart' as p;
// ignore: implementation_imports
import 'package:protoc_plugin/src/gen/google/protobuf/compiler/plugin.pb.dart';
// ignore: implementation_imports
import 'package:protoc_plugin/src/gen/google/protobuf/descriptor.pb.dart';
import 'package:protoc_plugin/protoc.dart';

import 'src/tools.dart';

/// Options (`build.yaml`): `proto_dir` (default `lib/proto`) holds the .proto
/// files and receives the Dart output, `swift_out` (default: `proto_dir`)
/// receives the `.pb.swift` files for the watch target.
Builder watchObjectBuilder(BuilderOptions options) => WatchObjectBuilder(
  protoDir: options.config['proto_dir'] as String? ?? 'lib/proto',
  swiftOut: options.config['swift_out'] as String?,
);

class WatchObjectBuilder implements Builder {
  final String protoDir;
  final String swiftOut;

  WatchObjectBuilder({required String protoDir, String? swiftOut})
    : protoDir = _trim(protoDir),
      swiftOut = _trim(swiftOut ?? protoDir);

  static String _trim(String dir) => p.posix.normalize(dir);

  @override
  Map<String, List<String>> get buildExtensions => {
    '^$protoDir/{{}}.proto': [
      '$protoDir/{{}}.pb.dart',
      '$protoDir/{{}}.pbenum.dart',
      '$protoDir/{{}}.pbjson.dart',
      '$swiftOut/{{}}.pb.swift',
    ],
  };

  /// Package path for a file protoc generated (named relative to
  /// `proto_dir`), or null if it is not a declared output (e.g. the
  /// `.pbserver.dart` of a `service`, which object transfer does not use).
  String? outputPath(String generated) {
    if (generated.endsWith('.pb.swift')) return '$swiftOut/$generated';
    const dart = ['.pb.dart', '.pbenum.dart', '.pbjson.dart'];
    if (dart.any(generated.endsWith)) return '$protoDir/$generated';
    return null;
  }

  @override
  Future<void> build(BuildStep buildStep) async {
    final input = buildStep.inputId;
    final proto = p.posix.relative(input.path, from: protoDir);
    final stem = p.posix.withoutExtension(proto);
    final tools = await ensureTools(log.info);

    final tmp = await Directory.systemTemp.createTemp('watch_object_builder');
    try {
      final includeDir = p.join(tmp.path, 'in');
      File(p.join(includeDir, proto))
        ..createSync(recursive: true)
        ..writeAsStringSync(await buildStep.readAsString(input));
      final swiftDir = Directory(p.join(tmp.path, 'swift'))..createSync();
      final descriptorSet = p.join(tmp.path, 'set.pb');
      await runProtoc(
        tools,
        includeDir: includeDir,
        proto: proto,
        swiftOut: swiftDir.path,
        descriptorSet: descriptorSet,
      );

      final swift = '$stem.pb.swift';
      await buildStep.writeAsString(
        AssetId(input.package, outputPath(swift)!),
        File(p.join(swiftDir.path, swift)).readAsStringSync(),
      );

      final descriptors = FileDescriptorSet.fromBuffer(
        File(descriptorSet).readAsBytesSync(),
      );
      for (final file in await generateDart(descriptors, proto)) {
        final path = outputPath(file.name);
        if (path == null) continue;
        await buildStep.writeAsString(
          AssetId(input.package, path),
          file.content,
        );
      }
    } finally {
      tmp.deleteSync(recursive: true);
    }
  }
}

/// Runs protoc_plugin's generator in-process, so no `protoc-gen-dart`
/// executable (and no `dart` binary next to the AOT-compiled builder) is needed.
Future<List<CodeGeneratorResponse_File>> generateDart(
  FileDescriptorSet descriptors,
  String proto,
) async {
  final request = CodeGeneratorRequest(
    fileToGenerate: [proto],
    protoFile: descriptors.file,
  );
  final out = StreamController<List<int>>();
  final bytes = out.stream.fold<List<int>>([], (all, b) => all..addAll(b));
  final sink = IOSink(out);
  await CodeGenerator(Stream.value(request.writeToBuffer()), sink).generate();
  await sink.close();
  final response = CodeGeneratorResponse.fromBuffer(await bytes);
  if (response.hasError()) {
    throw StateError('protoc_plugin: ${response.error}');
  }
  return response.file;
}
