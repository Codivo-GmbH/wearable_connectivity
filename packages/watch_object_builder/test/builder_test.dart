import 'dart:io';

import 'package:build/build.dart';
// ignore: implementation_imports
import 'package:protoc_plugin/src/gen/google/protobuf/descriptor.pb.dart';
import 'package:test/test.dart';
import 'package:watch_object_builder/watch_object_builder.dart';
import 'package:watch_object_builder/src/tools.dart';

void main() {
  test('extensions follow proto_dir and swift_out', () {
    final builder = watchObjectBuilder(
      const BuilderOptions({
        'proto_dir': 'lib/proto/',
        'swift_out': 'Watch App/Gen',
      }),
    );
    expect(builder.buildExtensions, {
      '^lib/proto/{{}}.proto': [
        'lib/proto/{{}}.pb.dart',
        'lib/proto/{{}}.pbenum.dart',
        'lib/proto/{{}}.pbjson.dart',
        'Watch App/Gen/{{}}.pb.swift',
      ],
    });
  });

  test('swift_out defaults to proto_dir, proto_dir to lib/proto', () {
    expect(
      watchObjectBuilder(BuilderOptions.empty).buildExtensions.values.single,
      contains('lib/proto/{{}}.pb.swift'),
    );
  });

  test(
    'generated files map to proto_dir / swift_out, undeclared ones are skipped',
    () {
      final builder = WatchObjectBuilder(
        protoDir: 'lib/proto',
        swiftOut: 'Watch App',
      );
      expect(builder.outputPath('sub/b.pb.swift'), 'Watch App/sub/b.pb.swift');
      expect(builder.outputPath('sub/b.pb.dart'), 'lib/proto/sub/b.pb.dart');
      expect(
        builder.outputPath('sub/b.pbenum.dart'),
        'lib/proto/sub/b.pbenum.dart',
      );
      expect(
        builder.outputPath('sub/b.pbjson.dart'),
        'lib/proto/sub/b.pbjson.dart',
      );
      expect(builder.outputPath('sub/b.pbserver.dart'), isNull);
    },
  );

  test(
    'protoc gets the Swift plugin, a descriptor set and the include dir',
    () {
      expect(
        protocArgs(
          const Tools('/t/protoc', '/t/protoc-gen-swift'),
          includeDir: '/in',
          proto: 'sub/b.proto',
          swiftOut: '/swift',
          descriptorSet: '/set.pb',
        ),
        [
          '--plugin=protoc-gen-swift=/t/protoc-gen-swift',
          '--swift_out=/swift',
          '--descriptor_set_out=/set.pb',
          '--include_source_info',
          '--proto_path=/in',
          'sub/b.proto',
        ],
      );
    },
  );

  test('tool version equals the lower bound in the root Package.swift', () {
    final manifest = File('../../Package.swift').readAsStringSync();
    expect(
      manifest,
      contains('swift-protobuf.git", from: "$swiftProtobufVersion"'),
    );
  });

  test('generates Dart in-process from a descriptor', () async {
    final descriptors = FileDescriptorSet(
      file: [
        FileDescriptorProto(
          name: 'demo.proto',
          package: 'fixture',
          syntax: 'proto3',
          messageType: [
            DescriptorProto(
              name: 'Demo',
              field: [
                FieldDescriptorProto(
                  name: 'name',
                  number: 1,
                  label: FieldDescriptorProto_Label.LABEL_OPTIONAL,
                  type: FieldDescriptorProto_Type.TYPE_STRING,
                  jsonName: 'name',
                ),
              ],
            ),
          ],
        ),
      ],
    );

    final files = await generateDart(descriptors, 'demo.proto');

    expect(
      files.map((f) => f.name),
      containsAll(['demo.pb.dart', 'demo.pbenum.dart', 'demo.pbjson.dart']),
    );
    expect(
      files.firstWhere((f) => f.name == 'demo.pb.dart').content,
      contains('class Demo extends \$pb.GeneratedMessage'),
    );
  });
}
