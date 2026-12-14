// This is a generated file - do not edit.
//
// Generated from demo.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

class Demo extends $pb.GeneratedMessage {
  factory Demo({
    $core.String? name,
    $core.int? depthCm,
  }) {
    final result = Demo._();
    if (name != null) result.name = name;
    if (depthCm != null) result.depthCm = depthCm;
    return result;
  }

  Demo._();

  factory Demo.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Demo()..mergeFromBuffer(data, registry);
  factory Demo.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Demo()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Demo',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'fixture'),
      createEmptyInstance: Demo.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..aI(2, _omitFieldNames ? '' : 'depthCm')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Demo clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Demo copyWith(void Function(Demo) updates) =>
      super.copyWith((message) => updates(message as Demo)) as Demo;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Demo() / Demo.new instead')
  static Demo create() => Demo._();
  static $pb.GeneratedMessage $_createMessage() => Demo._();
  @$core.override
  Demo createEmptyInstance() => Demo._();
  @$core.pragma('dart2js:noInline')
  static Demo getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Demo>(Demo.$_createMessage);
  static Demo? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get depthCm => $_getIZ(1);
  @$pb.TagNumber(2)
  set depthCm($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDepthCm() => $_has(1);
  @$pb.TagNumber(2)
  void clearDepthCm() => $_clearField(2);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
