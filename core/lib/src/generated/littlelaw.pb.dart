// This is a generated file - do not edit.
//
// Generated from littlelaw.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

/// 设备身份信息。device_id 与证书在首次启动时生成,终身不变。
class DeviceInfo extends $pb.GeneratedMessage {
  factory DeviceInfo({
    $core.String? deviceId,
    $core.String? deviceName,
    $core.String? platform,
    $core.String? certFingerprint,
    $core.int? port,
    $core.String? protocolVersion,
    $core.String? deviceModel,
    $core.List<$core.int>? certDer,
  }) {
    final result = DeviceInfo._();
    if (deviceId != null) result.deviceId = deviceId;
    if (deviceName != null) result.deviceName = deviceName;
    if (platform != null) result.platform = platform;
    if (certFingerprint != null) result.certFingerprint = certFingerprint;
    if (port != null) result.port = port;
    if (protocolVersion != null) result.protocolVersion = protocolVersion;
    if (deviceModel != null) result.deviceModel = deviceModel;
    if (certDer != null) result.certDer = certDer;
    return result;
  }

  DeviceInfo._();

  factory DeviceInfo.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceInfo()..mergeFromBuffer(data, registry);
  factory DeviceInfo.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceInfo()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeviceInfo',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: DeviceInfo.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..aOS(2, _omitFieldNames ? '' : 'deviceName')
    ..aOS(3, _omitFieldNames ? '' : 'platform')
    ..aOS(4, _omitFieldNames ? '' : 'certFingerprint')
    ..aI(5, _omitFieldNames ? '' : 'port')
    ..aOS(6, _omitFieldNames ? '' : 'protocolVersion')
    ..aOS(7, _omitFieldNames ? '' : 'deviceModel')
    ..a<$core.List<$core.int>>(
        8, _omitFieldNames ? '' : 'certDer', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceInfo clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceInfo copyWith(void Function(DeviceInfo) updates) =>
      super.copyWith((message) => updates(message as DeviceInfo)) as DeviceInfo;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use DeviceInfo() / DeviceInfo.new instead')
  static DeviceInfo create() => DeviceInfo._();
  static $pb.GeneratedMessage $_createMessage() => DeviceInfo._();
  @$core.override
  DeviceInfo createEmptyInstance() => DeviceInfo._();
  @$core.pragma('dart2js:noInline')
  static DeviceInfo getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeviceInfo>(DeviceInfo.$_createMessage);
  static DeviceInfo? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get deviceName => $_getSZ(1);
  @$pb.TagNumber(2)
  set deviceName($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDeviceName() => $_has(1);
  @$pb.TagNumber(2)
  void clearDeviceName() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get platform => $_getSZ(2);
  @$pb.TagNumber(3)
  set platform($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPlatform() => $_has(2);
  @$pb.TagNumber(3)
  void clearPlatform() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get certFingerprint => $_getSZ(3);
  @$pb.TagNumber(4)
  set certFingerprint($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasCertFingerprint() => $_has(3);
  @$pb.TagNumber(4)
  void clearCertFingerprint() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.int get port => $_getIZ(4);
  @$pb.TagNumber(5)
  set port($core.int value) => $_setSignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasPort() => $_has(4);
  @$pb.TagNumber(5)
  void clearPort() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.String get protocolVersion => $_getSZ(5);
  @$pb.TagNumber(6)
  set protocolVersion($core.String value) => $_setString(5, value);
  @$pb.TagNumber(6)
  $core.bool hasProtocolVersion() => $_has(5);
  @$pb.TagNumber(6)
  void clearProtocolVersion() => $_clearField(6);

  @$pb.TagNumber(7)
  $core.String get deviceModel => $_getSZ(6);
  @$pb.TagNumber(7)
  set deviceModel($core.String value) => $_setString(6, value);
  @$pb.TagNumber(7)
  $core.bool hasDeviceModel() => $_has(6);
  @$pb.TagNumber(7)
  void clearDeviceModel() => $_clearField(7);

  @$pb.TagNumber(8)
  $core.List<$core.int> get certDer => $_getN(7);
  @$pb.TagNumber(8)
  set certDer($core.List<$core.int> value) => $_setBytes(7, value);
  @$pb.TagNumber(8)
  $core.bool hasCertDer() => $_has(7);
  @$pb.TagNumber(8)
  void clearCertDer() => $_clearField(8);
}

/// UDP 发现报文。序列化后作为 UDP payload 直接发送。
class DiscoveryPacket extends $pb.GeneratedMessage {
  factory DiscoveryPacket({
    $core.int? magic,
    DeviceInfo? device,
    $fixnum.Int64? timestampMs,
    $core.List<$core.int>? certDer,
    $core.List<$core.int>? signature,
  }) {
    final result = DiscoveryPacket._();
    if (magic != null) result.magic = magic;
    if (device != null) result.device = device;
    if (timestampMs != null) result.timestampMs = timestampMs;
    if (certDer != null) result.certDer = certDer;
    if (signature != null) result.signature = signature;
    return result;
  }

  DiscoveryPacket._();

  factory DiscoveryPacket.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DiscoveryPacket()..mergeFromBuffer(data, registry);
  factory DiscoveryPacket.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DiscoveryPacket()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DiscoveryPacket',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: DiscoveryPacket.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'magic', fieldType: $pb.PbFieldType.OF3)
    ..aOM<DeviceInfo>(2, _omitFieldNames ? '' : 'device',
        subBuilder: DeviceInfo.$_createMessage)
    ..aInt64(3, _omitFieldNames ? '' : 'timestampMs')
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'certDer', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'signature', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DiscoveryPacket clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DiscoveryPacket copyWith(void Function(DiscoveryPacket) updates) =>
      super.copyWith((message) => updates(message as DiscoveryPacket))
          as DiscoveryPacket;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use DiscoveryPacket() / DiscoveryPacket.new instead')
  static DiscoveryPacket create() => DiscoveryPacket._();
  static $pb.GeneratedMessage $_createMessage() => DiscoveryPacket._();
  @$core.override
  DiscoveryPacket createEmptyInstance() => DiscoveryPacket._();
  @$core.pragma('dart2js:noInline')
  static DiscoveryPacket getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<DiscoveryPacket>(
          DiscoveryPacket.$_createMessage);
  static DiscoveryPacket? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get magic => $_getIZ(0);
  @$pb.TagNumber(1)
  set magic($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMagic() => $_has(0);
  @$pb.TagNumber(1)
  void clearMagic() => $_clearField(1);

  @$pb.TagNumber(2)
  DeviceInfo get device => $_getN(1);
  @$pb.TagNumber(2)
  set device(DeviceInfo value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasDevice() => $_has(1);
  @$pb.TagNumber(2)
  void clearDevice() => $_clearField(2);
  @$pb.TagNumber(2)
  DeviceInfo ensureDevice() => $_ensure(1);

  @$pb.TagNumber(3)
  $fixnum.Int64 get timestampMs => $_getI64(2);
  @$pb.TagNumber(3)
  set timestampMs($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasTimestampMs() => $_has(2);
  @$pb.TagNumber(3)
  void clearTimestampMs() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.List<$core.int> get certDer => $_getN(3);
  @$pb.TagNumber(4)
  set certDer($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasCertDer() => $_has(3);
  @$pb.TagNumber(4)
  void clearCertDer() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.List<$core.int> get signature => $_getN(4);
  @$pb.TagNumber(5)
  set signature($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasSignature() => $_has(4);
  @$pb.TagNumber(5)
  void clearSignature() => $_clearField(5);
}

class DeliverAnswerRequest extends $pb.GeneratedMessage {
  factory DeliverAnswerRequest({
    DeviceInfo? requester,
    $core.String? offerToken,
    $core.String? answerBlob,
  }) {
    final result = DeliverAnswerRequest._();
    if (requester != null) result.requester = requester;
    if (offerToken != null) result.offerToken = offerToken;
    if (answerBlob != null) result.answerBlob = answerBlob;
    return result;
  }

  DeliverAnswerRequest._();

  factory DeliverAnswerRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeliverAnswerRequest()..mergeFromBuffer(data, registry);
  factory DeliverAnswerRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeliverAnswerRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeliverAnswerRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: DeliverAnswerRequest.$_createMessage)
    ..aOM<DeviceInfo>(1, _omitFieldNames ? '' : 'requester',
        subBuilder: DeviceInfo.$_createMessage)
    ..aOS(2, _omitFieldNames ? '' : 'offerToken')
    ..aOS(3, _omitFieldNames ? '' : 'answerBlob')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeliverAnswerRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeliverAnswerRequest copyWith(void Function(DeliverAnswerRequest) updates) =>
      super.copyWith((message) => updates(message as DeliverAnswerRequest))
          as DeliverAnswerRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DeliverAnswerRequest() / DeliverAnswerRequest.new instead')
  static DeliverAnswerRequest create() => DeliverAnswerRequest._();
  static $pb.GeneratedMessage $_createMessage() => DeliverAnswerRequest._();
  @$core.override
  DeliverAnswerRequest createEmptyInstance() => DeliverAnswerRequest._();
  @$core.pragma('dart2js:noInline')
  static DeliverAnswerRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeliverAnswerRequest>(
          DeliverAnswerRequest.$_createMessage);
  static DeliverAnswerRequest? _defaultInstance;

  @$pb.TagNumber(1)
  DeviceInfo get requester => $_getN(0);
  @$pb.TagNumber(1)
  set requester(DeviceInfo value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasRequester() => $_has(0);
  @$pb.TagNumber(1)
  void clearRequester() => $_clearField(1);
  @$pb.TagNumber(1)
  DeviceInfo ensureRequester() => $_ensure(0);

  @$pb.TagNumber(2)
  $core.String get offerToken => $_getSZ(1);
  @$pb.TagNumber(2)
  set offerToken($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOfferToken() => $_has(1);
  @$pb.TagNumber(2)
  void clearOfferToken() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get answerBlob => $_getSZ(2);
  @$pb.TagNumber(3)
  set answerBlob($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasAnswerBlob() => $_has(2);
  @$pb.TagNumber(3)
  void clearAnswerBlob() => $_clearField(3);
}

class DeliverAnswerResponse extends $pb.GeneratedMessage {
  factory DeliverAnswerResponse({
    $core.bool? ok,
    $core.String? message,
  }) {
    final result = DeliverAnswerResponse._();
    if (ok != null) result.ok = ok;
    if (message != null) result.message = message;
    return result;
  }

  DeliverAnswerResponse._();

  factory DeliverAnswerResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeliverAnswerResponse()..mergeFromBuffer(data, registry);
  factory DeliverAnswerResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeliverAnswerResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeliverAnswerResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: DeliverAnswerResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'ok')
    ..aOS(2, _omitFieldNames ? '' : 'message')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeliverAnswerResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeliverAnswerResponse copyWith(
          void Function(DeliverAnswerResponse) updates) =>
      super.copyWith((message) => updates(message as DeliverAnswerResponse))
          as DeliverAnswerResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DeliverAnswerResponse() / DeliverAnswerResponse.new instead')
  static DeliverAnswerResponse create() => DeliverAnswerResponse._();
  static $pb.GeneratedMessage $_createMessage() => DeliverAnswerResponse._();
  @$core.override
  DeliverAnswerResponse createEmptyInstance() => DeliverAnswerResponse._();
  @$core.pragma('dart2js:noInline')
  static DeliverAnswerResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeliverAnswerResponse>(
          DeliverAnswerResponse.$_createMessage);
  static DeliverAnswerResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get ok => $_getBF(0);
  @$pb.TagNumber(1)
  set ok($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOk() => $_has(0);
  @$pb.TagNumber(1)
  void clearOk() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get message => $_getSZ(1);
  @$pb.TagNumber(2)
  set message($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessage() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessage() => $_clearField(2);
}

class TapPairRequest extends $pb.GeneratedMessage {
  factory TapPairRequest({
    DeviceInfo? requester,
    $core.String? tapToken,
  }) {
    final result = TapPairRequest._();
    if (requester != null) result.requester = requester;
    if (tapToken != null) result.tapToken = tapToken;
    return result;
  }

  TapPairRequest._();

  factory TapPairRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TapPairRequest()..mergeFromBuffer(data, registry);
  factory TapPairRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TapPairRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'TapPairRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: TapPairRequest.$_createMessage)
    ..aOM<DeviceInfo>(1, _omitFieldNames ? '' : 'requester',
        subBuilder: DeviceInfo.$_createMessage)
    ..aOS(2, _omitFieldNames ? '' : 'tapToken')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TapPairRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TapPairRequest copyWith(void Function(TapPairRequest) updates) =>
      super.copyWith((message) => updates(message as TapPairRequest))
          as TapPairRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use TapPairRequest() / TapPairRequest.new instead')
  static TapPairRequest create() => TapPairRequest._();
  static $pb.GeneratedMessage $_createMessage() => TapPairRequest._();
  @$core.override
  TapPairRequest createEmptyInstance() => TapPairRequest._();
  @$core.pragma('dart2js:noInline')
  static TapPairRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<TapPairRequest>(
          TapPairRequest.$_createMessage);
  static TapPairRequest? _defaultInstance;

  @$pb.TagNumber(1)
  DeviceInfo get requester => $_getN(0);
  @$pb.TagNumber(1)
  set requester(DeviceInfo value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasRequester() => $_has(0);
  @$pb.TagNumber(1)
  void clearRequester() => $_clearField(1);
  @$pb.TagNumber(1)
  DeviceInfo ensureRequester() => $_ensure(0);

  @$pb.TagNumber(2)
  $core.String get tapToken => $_getSZ(1);
  @$pb.TagNumber(2)
  set tapToken($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTapToken() => $_has(1);
  @$pb.TagNumber(2)
  void clearTapToken() => $_clearField(2);
}

class TapPairResponse extends $pb.GeneratedMessage {
  factory TapPairResponse({
    $core.bool? accepted,
    DeviceInfo? responder,
    $core.List<$core.int>? sessionToken,
    $core.String? message,
  }) {
    final result = TapPairResponse._();
    if (accepted != null) result.accepted = accepted;
    if (responder != null) result.responder = responder;
    if (sessionToken != null) result.sessionToken = sessionToken;
    if (message != null) result.message = message;
    return result;
  }

  TapPairResponse._();

  factory TapPairResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TapPairResponse()..mergeFromBuffer(data, registry);
  factory TapPairResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TapPairResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'TapPairResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: TapPairResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'accepted')
    ..aOM<DeviceInfo>(2, _omitFieldNames ? '' : 'responder',
        subBuilder: DeviceInfo.$_createMessage)
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'sessionToken', $pb.PbFieldType.OY)
    ..aOS(4, _omitFieldNames ? '' : 'message')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TapPairResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TapPairResponse copyWith(void Function(TapPairResponse) updates) =>
      super.copyWith((message) => updates(message as TapPairResponse))
          as TapPairResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use TapPairResponse() / TapPairResponse.new instead')
  static TapPairResponse create() => TapPairResponse._();
  static $pb.GeneratedMessage $_createMessage() => TapPairResponse._();
  @$core.override
  TapPairResponse createEmptyInstance() => TapPairResponse._();
  @$core.pragma('dart2js:noInline')
  static TapPairResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<TapPairResponse>(
          TapPairResponse.$_createMessage);
  static TapPairResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get accepted => $_getBF(0);
  @$pb.TagNumber(1)
  set accepted($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAccepted() => $_has(0);
  @$pb.TagNumber(1)
  void clearAccepted() => $_clearField(1);

  @$pb.TagNumber(2)
  DeviceInfo get responder => $_getN(1);
  @$pb.TagNumber(2)
  set responder(DeviceInfo value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasResponder() => $_has(1);
  @$pb.TagNumber(2)
  void clearResponder() => $_clearField(2);
  @$pb.TagNumber(2)
  DeviceInfo ensureResponder() => $_ensure(1);

  @$pb.TagNumber(3)
  $core.List<$core.int> get sessionToken => $_getN(2);
  @$pb.TagNumber(3)
  set sessionToken($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSessionToken() => $_has(2);
  @$pb.TagNumber(3)
  void clearSessionToken() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get message => $_getSZ(3);
  @$pb.TagNumber(4)
  set message($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasMessage() => $_has(3);
  @$pb.TagNumber(4)
  void clearMessage() => $_clearField(4);
}

class PairRequest extends $pb.GeneratedMessage {
  factory PairRequest({
    DeviceInfo? requester,
    $core.String? requestId,
  }) {
    final result = PairRequest._();
    if (requester != null) result.requester = requester;
    if (requestId != null) result.requestId = requestId;
    return result;
  }

  PairRequest._();

  factory PairRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairRequest()..mergeFromBuffer(data, registry);
  factory PairRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PairRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: PairRequest.$_createMessage)
    ..aOM<DeviceInfo>(1, _omitFieldNames ? '' : 'requester',
        subBuilder: DeviceInfo.$_createMessage)
    ..aOS(2, _omitFieldNames ? '' : 'requestId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairRequest copyWith(void Function(PairRequest) updates) =>
      super.copyWith((message) => updates(message as PairRequest))
          as PairRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PairRequest() / PairRequest.new instead')
  static PairRequest create() => PairRequest._();
  static $pb.GeneratedMessage $_createMessage() => PairRequest._();
  @$core.override
  PairRequest createEmptyInstance() => PairRequest._();
  @$core.pragma('dart2js:noInline')
  static PairRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PairRequest>(
          PairRequest.$_createMessage);
  static PairRequest? _defaultInstance;

  @$pb.TagNumber(1)
  DeviceInfo get requester => $_getN(0);
  @$pb.TagNumber(1)
  set requester(DeviceInfo value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasRequester() => $_has(0);
  @$pb.TagNumber(1)
  void clearRequester() => $_clearField(1);
  @$pb.TagNumber(1)
  DeviceInfo ensureRequester() => $_ensure(0);

  @$pb.TagNumber(2)
  $core.String get requestId => $_getSZ(1);
  @$pb.TagNumber(2)
  set requestId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasRequestId() => $_has(1);
  @$pb.TagNumber(2)
  void clearRequestId() => $_clearField(2);
}

class PairCancelRequest extends $pb.GeneratedMessage {
  factory PairCancelRequest({
    $core.String? requestId,
    $core.String? requesterId,
  }) {
    final result = PairCancelRequest._();
    if (requestId != null) result.requestId = requestId;
    if (requesterId != null) result.requesterId = requesterId;
    return result;
  }

  PairCancelRequest._();

  factory PairCancelRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairCancelRequest()..mergeFromBuffer(data, registry);
  factory PairCancelRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairCancelRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PairCancelRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: PairCancelRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'requestId')
    ..aOS(2, _omitFieldNames ? '' : 'requesterId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairCancelRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairCancelRequest copyWith(void Function(PairCancelRequest) updates) =>
      super.copyWith((message) => updates(message as PairCancelRequest))
          as PairCancelRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PairCancelRequest() / PairCancelRequest.new instead')
  static PairCancelRequest create() => PairCancelRequest._();
  static $pb.GeneratedMessage $_createMessage() => PairCancelRequest._();
  @$core.override
  PairCancelRequest createEmptyInstance() => PairCancelRequest._();
  @$core.pragma('dart2js:noInline')
  static PairCancelRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PairCancelRequest>(
          PairCancelRequest.$_createMessage);
  static PairCancelRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get requestId => $_getSZ(0);
  @$pb.TagNumber(1)
  set requestId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasRequestId() => $_has(0);
  @$pb.TagNumber(1)
  void clearRequestId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get requesterId => $_getSZ(1);
  @$pb.TagNumber(2)
  set requesterId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasRequesterId() => $_has(1);
  @$pb.TagNumber(2)
  void clearRequesterId() => $_clearField(2);
}

class PairCancelResponse extends $pb.GeneratedMessage {
  factory PairCancelResponse({
    $core.bool? ok,
  }) {
    final result = PairCancelResponse._();
    if (ok != null) result.ok = ok;
    return result;
  }

  PairCancelResponse._();

  factory PairCancelResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairCancelResponse()..mergeFromBuffer(data, registry);
  factory PairCancelResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairCancelResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PairCancelResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: PairCancelResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'ok')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairCancelResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairCancelResponse copyWith(void Function(PairCancelResponse) updates) =>
      super.copyWith((message) => updates(message as PairCancelResponse))
          as PairCancelResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PairCancelResponse() / PairCancelResponse.new instead')
  static PairCancelResponse create() => PairCancelResponse._();
  static $pb.GeneratedMessage $_createMessage() => PairCancelResponse._();
  @$core.override
  PairCancelResponse createEmptyInstance() => PairCancelResponse._();
  @$core.pragma('dart2js:noInline')
  static PairCancelResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PairCancelResponse>(
          PairCancelResponse.$_createMessage);
  static PairCancelResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get ok => $_getBF(0);
  @$pb.TagNumber(1)
  set ok($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOk() => $_has(0);
  @$pb.TagNumber(1)
  void clearOk() => $_clearField(1);
}

class PairResponse extends $pb.GeneratedMessage {
  factory PairResponse({
    $core.bool? accepted,
    DeviceInfo? responder,
    $core.List<$core.int>? sessionToken,
    $core.String? message,
    $core.String? confirmNonce,
  }) {
    final result = PairResponse._();
    if (accepted != null) result.accepted = accepted;
    if (responder != null) result.responder = responder;
    if (sessionToken != null) result.sessionToken = sessionToken;
    if (message != null) result.message = message;
    if (confirmNonce != null) result.confirmNonce = confirmNonce;
    return result;
  }

  PairResponse._();

  factory PairResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairResponse()..mergeFromBuffer(data, registry);
  factory PairResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PairResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: PairResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'accepted')
    ..aOM<DeviceInfo>(2, _omitFieldNames ? '' : 'responder',
        subBuilder: DeviceInfo.$_createMessage)
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'sessionToken', $pb.PbFieldType.OY)
    ..aOS(4, _omitFieldNames ? '' : 'message')
    ..aOS(5, _omitFieldNames ? '' : 'confirmNonce')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairResponse copyWith(void Function(PairResponse) updates) =>
      super.copyWith((message) => updates(message as PairResponse))
          as PairResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PairResponse() / PairResponse.new instead')
  static PairResponse create() => PairResponse._();
  static $pb.GeneratedMessage $_createMessage() => PairResponse._();
  @$core.override
  PairResponse createEmptyInstance() => PairResponse._();
  @$core.pragma('dart2js:noInline')
  static PairResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PairResponse>(
          PairResponse.$_createMessage);
  static PairResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get accepted => $_getBF(0);
  @$pb.TagNumber(1)
  set accepted($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAccepted() => $_has(0);
  @$pb.TagNumber(1)
  void clearAccepted() => $_clearField(1);

  @$pb.TagNumber(2)
  DeviceInfo get responder => $_getN(1);
  @$pb.TagNumber(2)
  set responder(DeviceInfo value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasResponder() => $_has(1);
  @$pb.TagNumber(2)
  void clearResponder() => $_clearField(2);
  @$pb.TagNumber(2)
  DeviceInfo ensureResponder() => $_ensure(1);

  @$pb.TagNumber(3)
  $core.List<$core.int> get sessionToken => $_getN(2);
  @$pb.TagNumber(3)
  set sessionToken($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSessionToken() => $_has(2);
  @$pb.TagNumber(3)
  void clearSessionToken() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get message => $_getSZ(3);
  @$pb.TagNumber(4)
  set message($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasMessage() => $_has(3);
  @$pb.TagNumber(4)
  void clearMessage() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get confirmNonce => $_getSZ(4);
  @$pb.TagNumber(5)
  set confirmNonce($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasConfirmNonce() => $_has(4);
  @$pb.TagNumber(5)
  void clearConfirmNonce() => $_clearField(5);
}

/// 两阶段提交第二阶段:发起方用身份私钥对
/// "pair-confirm-v1|request_id|nonce|responder_fingerprint" 签名,
/// 响应方用请求里的 cert_der 验签——纯转发者(无发起方私钥)无法伪造,
/// 响应方据此安全落库。
class PairConfirmRequest extends $pb.GeneratedMessage {
  factory PairConfirmRequest({
    $core.String? requestId,
    $core.String? requesterId,
    $core.List<$core.int>? signature,
  }) {
    final result = PairConfirmRequest._();
    if (requestId != null) result.requestId = requestId;
    if (requesterId != null) result.requesterId = requesterId;
    if (signature != null) result.signature = signature;
    return result;
  }

  PairConfirmRequest._();

  factory PairConfirmRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairConfirmRequest()..mergeFromBuffer(data, registry);
  factory PairConfirmRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairConfirmRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PairConfirmRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: PairConfirmRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'requestId')
    ..aOS(2, _omitFieldNames ? '' : 'requesterId')
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'signature', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairConfirmRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairConfirmRequest copyWith(void Function(PairConfirmRequest) updates) =>
      super.copyWith((message) => updates(message as PairConfirmRequest))
          as PairConfirmRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PairConfirmRequest() / PairConfirmRequest.new instead')
  static PairConfirmRequest create() => PairConfirmRequest._();
  static $pb.GeneratedMessage $_createMessage() => PairConfirmRequest._();
  @$core.override
  PairConfirmRequest createEmptyInstance() => PairConfirmRequest._();
  @$core.pragma('dart2js:noInline')
  static PairConfirmRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PairConfirmRequest>(
          PairConfirmRequest.$_createMessage);
  static PairConfirmRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get requestId => $_getSZ(0);
  @$pb.TagNumber(1)
  set requestId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasRequestId() => $_has(0);
  @$pb.TagNumber(1)
  void clearRequestId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get requesterId => $_getSZ(1);
  @$pb.TagNumber(2)
  set requesterId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasRequesterId() => $_has(1);
  @$pb.TagNumber(2)
  void clearRequesterId() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.List<$core.int> get signature => $_getN(2);
  @$pb.TagNumber(3)
  set signature($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSignature() => $_has(2);
  @$pb.TagNumber(3)
  void clearSignature() => $_clearField(3);
}

class PairConfirmResponse extends $pb.GeneratedMessage {
  factory PairConfirmResponse({
    $core.bool? ok,
    $core.String? message,
  }) {
    final result = PairConfirmResponse._();
    if (ok != null) result.ok = ok;
    if (message != null) result.message = message;
    return result;
  }

  PairConfirmResponse._();

  factory PairConfirmResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairConfirmResponse()..mergeFromBuffer(data, registry);
  factory PairConfirmResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PairConfirmResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PairConfirmResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: PairConfirmResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'ok')
    ..aOS(2, _omitFieldNames ? '' : 'message')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairConfirmResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PairConfirmResponse copyWith(void Function(PairConfirmResponse) updates) =>
      super.copyWith((message) => updates(message as PairConfirmResponse))
          as PairConfirmResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use PairConfirmResponse() / PairConfirmResponse.new instead')
  static PairConfirmResponse create() => PairConfirmResponse._();
  static $pb.GeneratedMessage $_createMessage() => PairConfirmResponse._();
  @$core.override
  PairConfirmResponse createEmptyInstance() => PairConfirmResponse._();
  @$core.pragma('dart2js:noInline')
  static PairConfirmResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PairConfirmResponse>(
          PairConfirmResponse.$_createMessage);
  static PairConfirmResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get ok => $_getBF(0);
  @$pb.TagNumber(1)
  set ok($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOk() => $_has(0);
  @$pb.TagNumber(1)
  void clearOk() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get message => $_getSZ(1);
  @$pb.TagNumber(2)
  set message($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessage() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessage() => $_clearField(2);
}

class UnpairRequest extends $pb.GeneratedMessage {
  factory UnpairRequest({
    $core.String? deviceId,
  }) {
    final result = UnpairRequest._();
    if (deviceId != null) result.deviceId = deviceId;
    return result;
  }

  UnpairRequest._();

  factory UnpairRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnpairRequest()..mergeFromBuffer(data, registry);
  factory UnpairRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnpairRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnpairRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: UnpairRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnpairRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnpairRequest copyWith(void Function(UnpairRequest) updates) =>
      super.copyWith((message) => updates(message as UnpairRequest))
          as UnpairRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use UnpairRequest() / UnpairRequest.new instead')
  static UnpairRequest create() => UnpairRequest._();
  static $pb.GeneratedMessage $_createMessage() => UnpairRequest._();
  @$core.override
  UnpairRequest createEmptyInstance() => UnpairRequest._();
  @$core.pragma('dart2js:noInline')
  static UnpairRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<UnpairRequest>(
          UnpairRequest.$_createMessage);
  static UnpairRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);
}

class UnpairResponse extends $pb.GeneratedMessage {
  factory UnpairResponse({
    $core.bool? ok,
  }) {
    final result = UnpairResponse._();
    if (ok != null) result.ok = ok;
    return result;
  }

  UnpairResponse._();

  factory UnpairResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnpairResponse()..mergeFromBuffer(data, registry);
  factory UnpairResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnpairResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnpairResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: UnpairResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'ok')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnpairResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnpairResponse copyWith(void Function(UnpairResponse) updates) =>
      super.copyWith((message) => updates(message as UnpairResponse))
          as UnpairResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use UnpairResponse() / UnpairResponse.new instead')
  static UnpairResponse create() => UnpairResponse._();
  static $pb.GeneratedMessage $_createMessage() => UnpairResponse._();
  @$core.override
  UnpairResponse createEmptyInstance() => UnpairResponse._();
  @$core.pragma('dart2js:noInline')
  static UnpairResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<UnpairResponse>(
          UnpairResponse.$_createMessage);
  static UnpairResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get ok => $_getBF(0);
  @$pb.TagNumber(1)
  set ok($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOk() => $_has(0);
  @$pb.TagNumber(1)
  void clearOk() => $_clearField(1);
}

enum Envelope_Payload {
  hello,
  chat,
  chatDeleted,
  clipboard,
  fileOffer,
  fileAnswer,
  fileCancel,
  syncAck,
  heartbeat,
  linkAuth,
  fileFetch,
  fileData,
  fileDataAck,
  callOffer,
  callAnswer,
  callCandidate,
  callEnd,
  groupSync,
  readReceipt,
  reaction,
  profileUpdate,
  noop,
  unpairNotice,
  notSet
}

class Envelope extends $pb.GeneratedMessage {
  factory Envelope({
    $core.String? id,
    Hello? hello,
    ChatMessage? chat,
    ChatDeleted? chatDeleted,
    ClipboardSync? clipboard,
    FileOffer? fileOffer,
    FileAnswer? fileAnswer,
    FileCancel? fileCancel,
    SyncAck? syncAck,
    Heartbeat? heartbeat,
    LinkAuth? linkAuth,
    FileFetchRequest? fileFetch,
    FileData? fileData,
    FileDataAck? fileDataAck,
    CallOffer? callOffer,
    CallAnswer? callAnswer,
    CallCandidate? callCandidate,
    CallEnd? callEnd,
    GroupSync? groupSync,
    ReadReceipt? readReceipt,
    ReactionUpdate? reaction,
    ProfileUpdate? profileUpdate,
    Noop? noop,
    UnpairNotice? unpairNotice,
  }) {
    final result = Envelope._();
    if (id != null) result.id = id;
    if (hello != null) result.hello = hello;
    if (chat != null) result.chat = chat;
    if (chatDeleted != null) result.chatDeleted = chatDeleted;
    if (clipboard != null) result.clipboard = clipboard;
    if (fileOffer != null) result.fileOffer = fileOffer;
    if (fileAnswer != null) result.fileAnswer = fileAnswer;
    if (fileCancel != null) result.fileCancel = fileCancel;
    if (syncAck != null) result.syncAck = syncAck;
    if (heartbeat != null) result.heartbeat = heartbeat;
    if (linkAuth != null) result.linkAuth = linkAuth;
    if (fileFetch != null) result.fileFetch = fileFetch;
    if (fileData != null) result.fileData = fileData;
    if (fileDataAck != null) result.fileDataAck = fileDataAck;
    if (callOffer != null) result.callOffer = callOffer;
    if (callAnswer != null) result.callAnswer = callAnswer;
    if (callCandidate != null) result.callCandidate = callCandidate;
    if (callEnd != null) result.callEnd = callEnd;
    if (groupSync != null) result.groupSync = groupSync;
    if (readReceipt != null) result.readReceipt = readReceipt;
    if (reaction != null) result.reaction = reaction;
    if (profileUpdate != null) result.profileUpdate = profileUpdate;
    if (noop != null) result.noop = noop;
    if (unpairNotice != null) result.unpairNotice = unpairNotice;
    return result;
  }

  Envelope._();

  factory Envelope.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Envelope()..mergeFromBuffer(data, registry);
  factory Envelope.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Envelope()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, Envelope_Payload> _Envelope_PayloadByTag = {
    2: Envelope_Payload.hello,
    3: Envelope_Payload.chat,
    4: Envelope_Payload.chatDeleted,
    5: Envelope_Payload.clipboard,
    6: Envelope_Payload.fileOffer,
    7: Envelope_Payload.fileAnswer,
    8: Envelope_Payload.fileCancel,
    9: Envelope_Payload.syncAck,
    10: Envelope_Payload.heartbeat,
    11: Envelope_Payload.linkAuth,
    12: Envelope_Payload.fileFetch,
    13: Envelope_Payload.fileData,
    14: Envelope_Payload.fileDataAck,
    15: Envelope_Payload.callOffer,
    16: Envelope_Payload.callAnswer,
    17: Envelope_Payload.callCandidate,
    18: Envelope_Payload.callEnd,
    19: Envelope_Payload.groupSync,
    20: Envelope_Payload.readReceipt,
    21: Envelope_Payload.reaction,
    22: Envelope_Payload.profileUpdate,
    23: Envelope_Payload.noop,
    24: Envelope_Payload.unpairNotice,
    0: Envelope_Payload.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Envelope',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: Envelope.$_createMessage)
    ..oo(0, [
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
      11,
      12,
      13,
      14,
      15,
      16,
      17,
      18,
      19,
      20,
      21,
      22,
      23,
      24
    ])
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOM<Hello>(2, _omitFieldNames ? '' : 'hello',
        subBuilder: Hello.$_createMessage)
    ..aOM<ChatMessage>(3, _omitFieldNames ? '' : 'chat',
        subBuilder: ChatMessage.$_createMessage)
    ..aOM<ChatDeleted>(4, _omitFieldNames ? '' : 'chatDeleted',
        subBuilder: ChatDeleted.$_createMessage)
    ..aOM<ClipboardSync>(5, _omitFieldNames ? '' : 'clipboard',
        subBuilder: ClipboardSync.$_createMessage)
    ..aOM<FileOffer>(6, _omitFieldNames ? '' : 'fileOffer',
        subBuilder: FileOffer.$_createMessage)
    ..aOM<FileAnswer>(7, _omitFieldNames ? '' : 'fileAnswer',
        subBuilder: FileAnswer.$_createMessage)
    ..aOM<FileCancel>(8, _omitFieldNames ? '' : 'fileCancel',
        subBuilder: FileCancel.$_createMessage)
    ..aOM<SyncAck>(9, _omitFieldNames ? '' : 'syncAck',
        subBuilder: SyncAck.$_createMessage)
    ..aOM<Heartbeat>(10, _omitFieldNames ? '' : 'heartbeat',
        subBuilder: Heartbeat.$_createMessage)
    ..aOM<LinkAuth>(11, _omitFieldNames ? '' : 'linkAuth',
        subBuilder: LinkAuth.$_createMessage)
    ..aOM<FileFetchRequest>(12, _omitFieldNames ? '' : 'fileFetch',
        subBuilder: FileFetchRequest.$_createMessage)
    ..aOM<FileData>(13, _omitFieldNames ? '' : 'fileData',
        subBuilder: FileData.$_createMessage)
    ..aOM<FileDataAck>(14, _omitFieldNames ? '' : 'fileDataAck',
        subBuilder: FileDataAck.$_createMessage)
    ..aOM<CallOffer>(15, _omitFieldNames ? '' : 'callOffer',
        subBuilder: CallOffer.$_createMessage)
    ..aOM<CallAnswer>(16, _omitFieldNames ? '' : 'callAnswer',
        subBuilder: CallAnswer.$_createMessage)
    ..aOM<CallCandidate>(17, _omitFieldNames ? '' : 'callCandidate',
        subBuilder: CallCandidate.$_createMessage)
    ..aOM<CallEnd>(18, _omitFieldNames ? '' : 'callEnd',
        subBuilder: CallEnd.$_createMessage)
    ..aOM<GroupSync>(19, _omitFieldNames ? '' : 'groupSync',
        subBuilder: GroupSync.$_createMessage)
    ..aOM<ReadReceipt>(20, _omitFieldNames ? '' : 'readReceipt',
        subBuilder: ReadReceipt.$_createMessage)
    ..aOM<ReactionUpdate>(21, _omitFieldNames ? '' : 'reaction',
        subBuilder: ReactionUpdate.$_createMessage)
    ..aOM<ProfileUpdate>(22, _omitFieldNames ? '' : 'profileUpdate',
        subBuilder: ProfileUpdate.$_createMessage)
    ..aOM<Noop>(23, _omitFieldNames ? '' : 'noop',
        subBuilder: Noop.$_createMessage)
    ..aOM<UnpairNotice>(24, _omitFieldNames ? '' : 'unpairNotice',
        subBuilder: UnpairNotice.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Envelope clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Envelope copyWith(void Function(Envelope) updates) =>
      super.copyWith((message) => updates(message as Envelope)) as Envelope;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Envelope() / Envelope.new instead')
  static Envelope create() => Envelope._();
  static $pb.GeneratedMessage $_createMessage() => Envelope._();
  @$core.override
  Envelope createEmptyInstance() => Envelope._();
  @$core.pragma('dart2js:noInline')
  static Envelope getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Envelope>(Envelope.$_createMessage);
  static Envelope? _defaultInstance;

  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  @$pb.TagNumber(7)
  @$pb.TagNumber(8)
  @$pb.TagNumber(9)
  @$pb.TagNumber(10)
  @$pb.TagNumber(11)
  @$pb.TagNumber(12)
  @$pb.TagNumber(13)
  @$pb.TagNumber(14)
  @$pb.TagNumber(15)
  @$pb.TagNumber(16)
  @$pb.TagNumber(17)
  @$pb.TagNumber(18)
  @$pb.TagNumber(19)
  @$pb.TagNumber(20)
  @$pb.TagNumber(21)
  @$pb.TagNumber(22)
  @$pb.TagNumber(23)
  @$pb.TagNumber(24)
  Envelope_Payload whichPayload() => _Envelope_PayloadByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  @$pb.TagNumber(7)
  @$pb.TagNumber(8)
  @$pb.TagNumber(9)
  @$pb.TagNumber(10)
  @$pb.TagNumber(11)
  @$pb.TagNumber(12)
  @$pb.TagNumber(13)
  @$pb.TagNumber(14)
  @$pb.TagNumber(15)
  @$pb.TagNumber(16)
  @$pb.TagNumber(17)
  @$pb.TagNumber(18)
  @$pb.TagNumber(19)
  @$pb.TagNumber(20)
  @$pb.TagNumber(21)
  @$pb.TagNumber(22)
  @$pb.TagNumber(23)
  @$pb.TagNumber(24)
  void clearPayload() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  Hello get hello => $_getN(1);
  @$pb.TagNumber(2)
  set hello(Hello value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasHello() => $_has(1);
  @$pb.TagNumber(2)
  void clearHello() => $_clearField(2);
  @$pb.TagNumber(2)
  Hello ensureHello() => $_ensure(1);

  @$pb.TagNumber(3)
  ChatMessage get chat => $_getN(2);
  @$pb.TagNumber(3)
  set chat(ChatMessage value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasChat() => $_has(2);
  @$pb.TagNumber(3)
  void clearChat() => $_clearField(3);
  @$pb.TagNumber(3)
  ChatMessage ensureChat() => $_ensure(2);

  @$pb.TagNumber(4)
  ChatDeleted get chatDeleted => $_getN(3);
  @$pb.TagNumber(4)
  set chatDeleted(ChatDeleted value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasChatDeleted() => $_has(3);
  @$pb.TagNumber(4)
  void clearChatDeleted() => $_clearField(4);
  @$pb.TagNumber(4)
  ChatDeleted ensureChatDeleted() => $_ensure(3);

  @$pb.TagNumber(5)
  ClipboardSync get clipboard => $_getN(4);
  @$pb.TagNumber(5)
  set clipboard(ClipboardSync value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasClipboard() => $_has(4);
  @$pb.TagNumber(5)
  void clearClipboard() => $_clearField(5);
  @$pb.TagNumber(5)
  ClipboardSync ensureClipboard() => $_ensure(4);

  @$pb.TagNumber(6)
  FileOffer get fileOffer => $_getN(5);
  @$pb.TagNumber(6)
  set fileOffer(FileOffer value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasFileOffer() => $_has(5);
  @$pb.TagNumber(6)
  void clearFileOffer() => $_clearField(6);
  @$pb.TagNumber(6)
  FileOffer ensureFileOffer() => $_ensure(5);

  @$pb.TagNumber(7)
  FileAnswer get fileAnswer => $_getN(6);
  @$pb.TagNumber(7)
  set fileAnswer(FileAnswer value) => $_setField(7, value);
  @$pb.TagNumber(7)
  $core.bool hasFileAnswer() => $_has(6);
  @$pb.TagNumber(7)
  void clearFileAnswer() => $_clearField(7);
  @$pb.TagNumber(7)
  FileAnswer ensureFileAnswer() => $_ensure(6);

  @$pb.TagNumber(8)
  FileCancel get fileCancel => $_getN(7);
  @$pb.TagNumber(8)
  set fileCancel(FileCancel value) => $_setField(8, value);
  @$pb.TagNumber(8)
  $core.bool hasFileCancel() => $_has(7);
  @$pb.TagNumber(8)
  void clearFileCancel() => $_clearField(8);
  @$pb.TagNumber(8)
  FileCancel ensureFileCancel() => $_ensure(7);

  @$pb.TagNumber(9)
  SyncAck get syncAck => $_getN(8);
  @$pb.TagNumber(9)
  set syncAck(SyncAck value) => $_setField(9, value);
  @$pb.TagNumber(9)
  $core.bool hasSyncAck() => $_has(8);
  @$pb.TagNumber(9)
  void clearSyncAck() => $_clearField(9);
  @$pb.TagNumber(9)
  SyncAck ensureSyncAck() => $_ensure(8);

  @$pb.TagNumber(10)
  Heartbeat get heartbeat => $_getN(9);
  @$pb.TagNumber(10)
  set heartbeat(Heartbeat value) => $_setField(10, value);
  @$pb.TagNumber(10)
  $core.bool hasHeartbeat() => $_has(9);
  @$pb.TagNumber(10)
  void clearHeartbeat() => $_clearField(10);
  @$pb.TagNumber(10)
  Heartbeat ensureHeartbeat() => $_ensure(9);

  @$pb.TagNumber(11)
  LinkAuth get linkAuth => $_getN(10);
  @$pb.TagNumber(11)
  set linkAuth(LinkAuth value) => $_setField(11, value);
  @$pb.TagNumber(11)
  $core.bool hasLinkAuth() => $_has(10);
  @$pb.TagNumber(11)
  void clearLinkAuth() => $_clearField(11);
  @$pb.TagNumber(11)
  LinkAuth ensureLinkAuth() => $_ensure(10);

  @$pb.TagNumber(12)
  FileFetchRequest get fileFetch => $_getN(11);
  @$pb.TagNumber(12)
  set fileFetch(FileFetchRequest value) => $_setField(12, value);
  @$pb.TagNumber(12)
  $core.bool hasFileFetch() => $_has(11);
  @$pb.TagNumber(12)
  void clearFileFetch() => $_clearField(12);
  @$pb.TagNumber(12)
  FileFetchRequest ensureFileFetch() => $_ensure(11);

  @$pb.TagNumber(13)
  FileData get fileData => $_getN(12);
  @$pb.TagNumber(13)
  set fileData(FileData value) => $_setField(13, value);
  @$pb.TagNumber(13)
  $core.bool hasFileData() => $_has(12);
  @$pb.TagNumber(13)
  void clearFileData() => $_clearField(13);
  @$pb.TagNumber(13)
  FileData ensureFileData() => $_ensure(12);

  @$pb.TagNumber(14)
  FileDataAck get fileDataAck => $_getN(13);
  @$pb.TagNumber(14)
  set fileDataAck(FileDataAck value) => $_setField(14, value);
  @$pb.TagNumber(14)
  $core.bool hasFileDataAck() => $_has(13);
  @$pb.TagNumber(14)
  void clearFileDataAck() => $_clearField(14);
  @$pb.TagNumber(14)
  FileDataAck ensureFileDataAck() => $_ensure(13);

  @$pb.TagNumber(15)
  CallOffer get callOffer => $_getN(14);
  @$pb.TagNumber(15)
  set callOffer(CallOffer value) => $_setField(15, value);
  @$pb.TagNumber(15)
  $core.bool hasCallOffer() => $_has(14);
  @$pb.TagNumber(15)
  void clearCallOffer() => $_clearField(15);
  @$pb.TagNumber(15)
  CallOffer ensureCallOffer() => $_ensure(14);

  @$pb.TagNumber(16)
  CallAnswer get callAnswer => $_getN(15);
  @$pb.TagNumber(16)
  set callAnswer(CallAnswer value) => $_setField(16, value);
  @$pb.TagNumber(16)
  $core.bool hasCallAnswer() => $_has(15);
  @$pb.TagNumber(16)
  void clearCallAnswer() => $_clearField(16);
  @$pb.TagNumber(16)
  CallAnswer ensureCallAnswer() => $_ensure(15);

  @$pb.TagNumber(17)
  CallCandidate get callCandidate => $_getN(16);
  @$pb.TagNumber(17)
  set callCandidate(CallCandidate value) => $_setField(17, value);
  @$pb.TagNumber(17)
  $core.bool hasCallCandidate() => $_has(16);
  @$pb.TagNumber(17)
  void clearCallCandidate() => $_clearField(17);
  @$pb.TagNumber(17)
  CallCandidate ensureCallCandidate() => $_ensure(16);

  @$pb.TagNumber(18)
  CallEnd get callEnd => $_getN(17);
  @$pb.TagNumber(18)
  set callEnd(CallEnd value) => $_setField(18, value);
  @$pb.TagNumber(18)
  $core.bool hasCallEnd() => $_has(17);
  @$pb.TagNumber(18)
  void clearCallEnd() => $_clearField(18);
  @$pb.TagNumber(18)
  CallEnd ensureCallEnd() => $_ensure(17);

  @$pb.TagNumber(19)
  GroupSync get groupSync => $_getN(18);
  @$pb.TagNumber(19)
  set groupSync(GroupSync value) => $_setField(19, value);
  @$pb.TagNumber(19)
  $core.bool hasGroupSync() => $_has(18);
  @$pb.TagNumber(19)
  void clearGroupSync() => $_clearField(19);
  @$pb.TagNumber(19)
  GroupSync ensureGroupSync() => $_ensure(18);

  @$pb.TagNumber(20)
  ReadReceipt get readReceipt => $_getN(19);
  @$pb.TagNumber(20)
  set readReceipt(ReadReceipt value) => $_setField(20, value);
  @$pb.TagNumber(20)
  $core.bool hasReadReceipt() => $_has(19);
  @$pb.TagNumber(20)
  void clearReadReceipt() => $_clearField(20);
  @$pb.TagNumber(20)
  ReadReceipt ensureReadReceipt() => $_ensure(19);

  @$pb.TagNumber(21)
  ReactionUpdate get reaction => $_getN(20);
  @$pb.TagNumber(21)
  set reaction(ReactionUpdate value) => $_setField(21, value);
  @$pb.TagNumber(21)
  $core.bool hasReaction() => $_has(20);
  @$pb.TagNumber(21)
  void clearReaction() => $_clearField(21);
  @$pb.TagNumber(21)
  ReactionUpdate ensureReaction() => $_ensure(20);

  @$pb.TagNumber(22)
  ProfileUpdate get profileUpdate => $_getN(21);
  @$pb.TagNumber(22)
  set profileUpdate(ProfileUpdate value) => $_setField(22, value);
  @$pb.TagNumber(22)
  $core.bool hasProfileUpdate() => $_has(21);
  @$pb.TagNumber(22)
  void clearProfileUpdate() => $_clearField(22);
  @$pb.TagNumber(22)
  ProfileUpdate ensureProfileUpdate() => $_ensure(21);

  @$pb.TagNumber(23)
  Noop get noop => $_getN(22);
  @$pb.TagNumber(23)
  set noop(Noop value) => $_setField(23, value);
  @$pb.TagNumber(23)
  $core.bool hasNoop() => $_has(22);
  @$pb.TagNumber(23)
  void clearNoop() => $_clearField(23);
  @$pb.TagNumber(23)
  Noop ensureNoop() => $_ensure(22);

  @$pb.TagNumber(24)
  UnpairNotice get unpairNotice => $_getN(23);
  @$pb.TagNumber(24)
  set unpairNotice(UnpairNotice value) => $_setField(24, value);
  @$pb.TagNumber(24)
  $core.bool hasUnpairNotice() => $_has(23);
  @$pb.TagNumber(24)
  void clearUnpairNotice() => $_clearField(24);
  @$pb.TagNumber(24)
  UnpairNotice ensureUnpairNotice() => $_ensure(23);
}

/// / 游标占位:发送方某序号上的墓碑已过期不再补发,用此空操作
/// / 让接收方游标能连续推进(直接跳过会造成永久空洞,ACK 卡死)。
class Noop extends $pb.GeneratedMessage {
  factory Noop({
    $fixnum.Int64? opSeq,
  }) {
    final result = Noop._();
    if (opSeq != null) result.opSeq = opSeq;
    return result;
  }

  Noop._();

  factory Noop.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Noop()..mergeFromBuffer(data, registry);
  factory Noop.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Noop()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Noop',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: Noop.$_createMessage)
    ..aInt64(1, _omitFieldNames ? '' : 'opSeq')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Noop clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Noop copyWith(void Function(Noop) updates) =>
      super.copyWith((message) => updates(message as Noop)) as Noop;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Noop() / Noop.new instead')
  static Noop create() => Noop._();
  static $pb.GeneratedMessage $_createMessage() => Noop._();
  @$core.override
  Noop createEmptyInstance() => Noop._();
  @$core.pragma('dart2js:noInline')
  static Noop getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Noop>(Noop.$_createMessage);
  static Noop? _defaultInstance;

  @$pb.TagNumber(1)
  $fixnum.Int64 get opSeq => $_getI64(0);
  @$pb.TagNumber(1)
  set opSeq($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOpSeq() => $_has(0);
  @$pb.TagNumber(1)
  void clearOpSeq() => $_clearField(1);
}

/// / 解绑通知:收到方删除本地信任关系与会话,并落墓碑系统消息。
class UnpairNotice extends $pb.GeneratedMessage {
  factory UnpairNotice({
    $core.String? deviceId,
  }) {
    final result = UnpairNotice._();
    if (deviceId != null) result.deviceId = deviceId;
    return result;
  }

  UnpairNotice._();

  factory UnpairNotice.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnpairNotice()..mergeFromBuffer(data, registry);
  factory UnpairNotice.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnpairNotice()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnpairNotice',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: UnpairNotice.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnpairNotice clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnpairNotice copyWith(void Function(UnpairNotice) updates) =>
      super.copyWith((message) => updates(message as UnpairNotice))
          as UnpairNotice;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use UnpairNotice() / UnpairNotice.new instead')
  static UnpairNotice create() => UnpairNotice._();
  static $pb.GeneratedMessage $_createMessage() => UnpairNotice._();
  @$core.override
  UnpairNotice createEmptyInstance() => UnpairNotice._();
  @$core.pragma('dart2js:noInline')
  static UnpairNotice getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<UnpairNotice>(
          UnpairNotice.$_createMessage);
  static UnpairNotice? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);
}

/// / 个人资料:名称 + 头像 PNG(≤96KB),会话建立时互推,变更时广播。
class ProfileUpdate extends $pb.GeneratedMessage {
  factory ProfileUpdate({
    $core.String? deviceName,
    $core.List<$core.int>? avatarPng,
    $fixnum.Int64? opSeq,
  }) {
    final result = ProfileUpdate._();
    if (deviceName != null) result.deviceName = deviceName;
    if (avatarPng != null) result.avatarPng = avatarPng;
    if (opSeq != null) result.opSeq = opSeq;
    return result;
  }

  ProfileUpdate._();

  factory ProfileUpdate.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ProfileUpdate()..mergeFromBuffer(data, registry);
  factory ProfileUpdate.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ProfileUpdate()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ProfileUpdate',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: ProfileUpdate.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceName')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'avatarPng', $pb.PbFieldType.OY)
    ..aInt64(3, _omitFieldNames ? '' : 'opSeq')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ProfileUpdate clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ProfileUpdate copyWith(void Function(ProfileUpdate) updates) =>
      super.copyWith((message) => updates(message as ProfileUpdate))
          as ProfileUpdate;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ProfileUpdate() / ProfileUpdate.new instead')
  static ProfileUpdate create() => ProfileUpdate._();
  static $pb.GeneratedMessage $_createMessage() => ProfileUpdate._();
  @$core.override
  ProfileUpdate createEmptyInstance() => ProfileUpdate._();
  @$core.pragma('dart2js:noInline')
  static ProfileUpdate getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ProfileUpdate>(
          ProfileUpdate.$_createMessage);
  static ProfileUpdate? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get deviceName => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceName($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceName() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceName() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get avatarPng => $_getN(1);
  @$pb.TagNumber(2)
  set avatarPng($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasAvatarPng() => $_has(1);
  @$pb.TagNumber(2)
  void clearAvatarPng() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get opSeq => $_getI64(2);
  @$pb.TagNumber(3)
  set opSeq($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasOpSeq() => $_has(2);
  @$pb.TagNumber(3)
  void clearOpSeq() => $_clearField(3);
}

/// / 已读回执:接收方告知原作者"这些消息我已读"。
/// / 原作者按 msg_id 置 read 标记(仅自己发的消息生效)。
class ReadReceipt extends $pb.GeneratedMessage {
  factory ReadReceipt({
    $core.String? reader,
    $core.String? convPeer,
    $core.String? groupId,
    $core.Iterable<$core.String>? msgIds,
    $fixnum.Int64? opSeq,
  }) {
    final result = ReadReceipt._();
    if (reader != null) result.reader = reader;
    if (convPeer != null) result.convPeer = convPeer;
    if (groupId != null) result.groupId = groupId;
    if (msgIds != null) result.msgIds.addAll(msgIds);
    if (opSeq != null) result.opSeq = opSeq;
    return result;
  }

  ReadReceipt._();

  factory ReadReceipt.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReadReceipt()..mergeFromBuffer(data, registry);
  factory ReadReceipt.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReadReceipt()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ReadReceipt',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: ReadReceipt.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'reader')
    ..aOS(2, _omitFieldNames ? '' : 'convPeer')
    ..aOS(3, _omitFieldNames ? '' : 'groupId')
    ..pPS(4, _omitFieldNames ? '' : 'msgIds')
    ..aInt64(5, _omitFieldNames ? '' : 'opSeq')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReadReceipt clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReadReceipt copyWith(void Function(ReadReceipt) updates) =>
      super.copyWith((message) => updates(message as ReadReceipt))
          as ReadReceipt;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ReadReceipt() / ReadReceipt.new instead')
  static ReadReceipt create() => ReadReceipt._();
  static $pb.GeneratedMessage $_createMessage() => ReadReceipt._();
  @$core.override
  ReadReceipt createEmptyInstance() => ReadReceipt._();
  @$core.pragma('dart2js:noInline')
  static ReadReceipt getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ReadReceipt>(
          ReadReceipt.$_createMessage);
  static ReadReceipt? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get reader => $_getSZ(0);
  @$pb.TagNumber(1)
  set reader($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasReader() => $_has(0);
  @$pb.TagNumber(1)
  void clearReader() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get convPeer => $_getSZ(1);
  @$pb.TagNumber(2)
  set convPeer($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasConvPeer() => $_has(1);
  @$pb.TagNumber(2)
  void clearConvPeer() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get groupId => $_getSZ(2);
  @$pb.TagNumber(3)
  set groupId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasGroupId() => $_has(2);
  @$pb.TagNumber(3)
  void clearGroupId() => $_clearField(3);

  @$pb.TagNumber(4)
  $pb.PbList<$core.String> get msgIds => $_getList(3);

  @$pb.TagNumber(5)
  $fixnum.Int64 get opSeq => $_getI64(4);
  @$pb.TagNumber(5)
  set opSeq($fixnum.Int64 value) => $_setInt64(4, value);
  @$pb.TagNumber(5)
  $core.bool hasOpSeq() => $_has(4);
  @$pb.TagNumber(5)
  void clearOpSeq() => $_clearField(5);
}

/// / 表情回应:单设备单 emoji 的增量更新(设/取消),天然可交换、幂等,
/// / 无需 LWW 冲突消解。emoji 为空 = 取消该设备的回应。
class ReactionUpdate extends $pb.GeneratedMessage {
  factory ReactionUpdate({
    $core.String? msgId,
    $core.String? groupId,
    $core.String? convPeer,
    $core.String? deviceId,
    $core.String? emoji,
    $fixnum.Int64? opSeq,
  }) {
    final result = ReactionUpdate._();
    if (msgId != null) result.msgId = msgId;
    if (groupId != null) result.groupId = groupId;
    if (convPeer != null) result.convPeer = convPeer;
    if (deviceId != null) result.deviceId = deviceId;
    if (emoji != null) result.emoji = emoji;
    if (opSeq != null) result.opSeq = opSeq;
    return result;
  }

  ReactionUpdate._();

  factory ReactionUpdate.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReactionUpdate()..mergeFromBuffer(data, registry);
  factory ReactionUpdate.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReactionUpdate()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ReactionUpdate',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: ReactionUpdate.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'msgId')
    ..aOS(2, _omitFieldNames ? '' : 'groupId')
    ..aOS(3, _omitFieldNames ? '' : 'convPeer')
    ..aOS(4, _omitFieldNames ? '' : 'deviceId')
    ..aOS(5, _omitFieldNames ? '' : 'emoji')
    ..aInt64(6, _omitFieldNames ? '' : 'opSeq')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReactionUpdate clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReactionUpdate copyWith(void Function(ReactionUpdate) updates) =>
      super.copyWith((message) => updates(message as ReactionUpdate))
          as ReactionUpdate;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ReactionUpdate() / ReactionUpdate.new instead')
  static ReactionUpdate create() => ReactionUpdate._();
  static $pb.GeneratedMessage $_createMessage() => ReactionUpdate._();
  @$core.override
  ReactionUpdate createEmptyInstance() => ReactionUpdate._();
  @$core.pragma('dart2js:noInline')
  static ReactionUpdate getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ReactionUpdate>(
          ReactionUpdate.$_createMessage);
  static ReactionUpdate? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get msgId => $_getSZ(0);
  @$pb.TagNumber(1)
  set msgId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMsgId() => $_has(0);
  @$pb.TagNumber(1)
  void clearMsgId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get groupId => $_getSZ(1);
  @$pb.TagNumber(2)
  set groupId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasGroupId() => $_has(1);
  @$pb.TagNumber(2)
  void clearGroupId() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get convPeer => $_getSZ(2);
  @$pb.TagNumber(3)
  set convPeer($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasConvPeer() => $_has(2);
  @$pb.TagNumber(3)
  void clearConvPeer() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get deviceId => $_getSZ(3);
  @$pb.TagNumber(4)
  set deviceId($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasDeviceId() => $_has(3);
  @$pb.TagNumber(4)
  void clearDeviceId() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get emoji => $_getSZ(4);
  @$pb.TagNumber(5)
  set emoji($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasEmoji() => $_has(4);
  @$pb.TagNumber(5)
  void clearEmoji() => $_clearField(5);

  @$pb.TagNumber(6)
  $fixnum.Int64 get opSeq => $_getI64(5);
  @$pb.TagNumber(6)
  set opSeq($fixnum.Int64 value) => $_setInt64(5, value);
  @$pb.TagNumber(6)
  $core.bool hasOpSeq() => $_has(5);
  @$pb.TagNumber(6)
  void clearOpSeq() => $_clearField(6);
}

/// 群定义:建群或修改群时扇出给全体成员 + 我的设备。
class GroupSync extends $pb.GeneratedMessage {
  factory GroupSync({
    $core.String? groupId,
    $core.String? name,
    $core.Iterable<$core.String>? memberIds,
    $fixnum.Int64? createdAtMs,
    $core.bool? dissolved,
    $core.List<$core.int>? avatarPng,
    $fixnum.Int64? opSeq,
  }) {
    final result = GroupSync._();
    if (groupId != null) result.groupId = groupId;
    if (name != null) result.name = name;
    if (memberIds != null) result.memberIds.addAll(memberIds);
    if (createdAtMs != null) result.createdAtMs = createdAtMs;
    if (dissolved != null) result.dissolved = dissolved;
    if (avatarPng != null) result.avatarPng = avatarPng;
    if (opSeq != null) result.opSeq = opSeq;
    return result;
  }

  GroupSync._();

  factory GroupSync.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GroupSync()..mergeFromBuffer(data, registry);
  factory GroupSync.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GroupSync()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GroupSync',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: GroupSync.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'groupId')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..pPS(3, _omitFieldNames ? '' : 'memberIds')
    ..aInt64(4, _omitFieldNames ? '' : 'createdAtMs')
    ..aOB(5, _omitFieldNames ? '' : 'dissolved')
    ..a<$core.List<$core.int>>(
        6, _omitFieldNames ? '' : 'avatarPng', $pb.PbFieldType.OY)
    ..aInt64(7, _omitFieldNames ? '' : 'opSeq')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GroupSync clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GroupSync copyWith(void Function(GroupSync) updates) =>
      super.copyWith((message) => updates(message as GroupSync)) as GroupSync;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use GroupSync() / GroupSync.new instead')
  static GroupSync create() => GroupSync._();
  static $pb.GeneratedMessage $_createMessage() => GroupSync._();
  @$core.override
  GroupSync createEmptyInstance() => GroupSync._();
  @$core.pragma('dart2js:noInline')
  static GroupSync getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GroupSync>(GroupSync.$_createMessage);
  static GroupSync? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get groupId => $_getSZ(0);
  @$pb.TagNumber(1)
  set groupId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasGroupId() => $_has(0);
  @$pb.TagNumber(1)
  void clearGroupId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);

  @$pb.TagNumber(3)
  $pb.PbList<$core.String> get memberIds => $_getList(2);

  @$pb.TagNumber(4)
  $fixnum.Int64 get createdAtMs => $_getI64(3);
  @$pb.TagNumber(4)
  set createdAtMs($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasCreatedAtMs() => $_has(3);
  @$pb.TagNumber(4)
  void clearCreatedAtMs() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.bool get dissolved => $_getBF(4);
  @$pb.TagNumber(5)
  set dissolved($core.bool value) => $_setBool(4, value);
  @$pb.TagNumber(5)
  $core.bool hasDissolved() => $_has(4);
  @$pb.TagNumber(5)
  void clearDissolved() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.List<$core.int> get avatarPng => $_getN(5);
  @$pb.TagNumber(6)
  set avatarPng($core.List<$core.int> value) => $_setBytes(5, value);
  @$pb.TagNumber(6)
  $core.bool hasAvatarPng() => $_has(5);
  @$pb.TagNumber(6)
  void clearAvatarPng() => $_clearField(6);

  @$pb.TagNumber(7)
  $fixnum.Int64 get opSeq => $_getI64(6);
  @$pb.TagNumber(7)
  set opSeq($fixnum.Int64 value) => $_setInt64(6, value);
  @$pb.TagNumber(7)
  $core.bool hasOpSeq() => $_has(6);
  @$pb.TagNumber(7)
  void clearOpSeq() => $_clearField(7);
}

/// 信封式文件数据回执:接收方每写入一帧回报已落盘偏移,
/// 发送方按窗口(8 帧)控制发送节奏,防止慢链路撑爆缓冲。
class FileDataAck extends $pb.GeneratedMessage {
  factory FileDataAck({
    $core.String? fileId,
    $fixnum.Int64? ackedOffset,
    $core.int? attempt,
  }) {
    final result = FileDataAck._();
    if (fileId != null) result.fileId = fileId;
    if (ackedOffset != null) result.ackedOffset = ackedOffset;
    if (attempt != null) result.attempt = attempt;
    return result;
  }

  FileDataAck._();

  factory FileDataAck.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileDataAck()..mergeFromBuffer(data, registry);
  factory FileDataAck.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileDataAck()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileDataAck',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: FileDataAck.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'fileId')
    ..aInt64(2, _omitFieldNames ? '' : 'ackedOffset')
    ..aI(3, _omitFieldNames ? '' : 'attempt', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileDataAck clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileDataAck copyWith(void Function(FileDataAck) updates) =>
      super.copyWith((message) => updates(message as FileDataAck))
          as FileDataAck;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileDataAck() / FileDataAck.new instead')
  static FileDataAck create() => FileDataAck._();
  static $pb.GeneratedMessage $_createMessage() => FileDataAck._();
  @$core.override
  FileDataAck createEmptyInstance() => FileDataAck._();
  @$core.pragma('dart2js:noInline')
  static FileDataAck getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<FileDataAck>(
          FileDataAck.$_createMessage);
  static FileDataAck? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get fileId => $_getSZ(0);
  @$pb.TagNumber(1)
  set fileId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFileId() => $_has(0);
  @$pb.TagNumber(1)
  void clearFileId() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get ackedOffset => $_getI64(1);
  @$pb.TagNumber(2)
  set ackedOffset($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasAckedOffset() => $_has(1);
  @$pb.TagNumber(2)
  void clearAckedOffset() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get attempt => $_getIZ(2);
  @$pb.TagNumber(3)
  set attempt($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasAttempt() => $_has(2);
  @$pb.TagNumber(3)
  void clearAttempt() => $_clearField(3);
}

class CallOffer extends $pb.GeneratedMessage {
  factory CallOffer({
    $core.String? callId,
    $core.String? sdp,
    $core.bool? video,
  }) {
    final result = CallOffer._();
    if (callId != null) result.callId = callId;
    if (sdp != null) result.sdp = sdp;
    if (video != null) result.video = video;
    return result;
  }

  CallOffer._();

  factory CallOffer.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CallOffer()..mergeFromBuffer(data, registry);
  factory CallOffer.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CallOffer()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CallOffer',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: CallOffer.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'callId')
    ..aOS(2, _omitFieldNames ? '' : 'sdp')
    ..aOB(3, _omitFieldNames ? '' : 'video')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CallOffer clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CallOffer copyWith(void Function(CallOffer) updates) =>
      super.copyWith((message) => updates(message as CallOffer)) as CallOffer;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CallOffer() / CallOffer.new instead')
  static CallOffer create() => CallOffer._();
  static $pb.GeneratedMessage $_createMessage() => CallOffer._();
  @$core.override
  CallOffer createEmptyInstance() => CallOffer._();
  @$core.pragma('dart2js:noInline')
  static CallOffer getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CallOffer>(CallOffer.$_createMessage);
  static CallOffer? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get callId => $_getSZ(0);
  @$pb.TagNumber(1)
  set callId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCallId() => $_has(0);
  @$pb.TagNumber(1)
  void clearCallId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get sdp => $_getSZ(1);
  @$pb.TagNumber(2)
  set sdp($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSdp() => $_has(1);
  @$pb.TagNumber(2)
  void clearSdp() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.bool get video => $_getBF(2);
  @$pb.TagNumber(3)
  set video($core.bool value) => $_setBool(2, value);
  @$pb.TagNumber(3)
  $core.bool hasVideo() => $_has(2);
  @$pb.TagNumber(3)
  void clearVideo() => $_clearField(3);
}

class CallAnswer extends $pb.GeneratedMessage {
  factory CallAnswer({
    $core.String? callId,
    $core.String? sdp,
    $core.bool? accepted,
  }) {
    final result = CallAnswer._();
    if (callId != null) result.callId = callId;
    if (sdp != null) result.sdp = sdp;
    if (accepted != null) result.accepted = accepted;
    return result;
  }

  CallAnswer._();

  factory CallAnswer.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CallAnswer()..mergeFromBuffer(data, registry);
  factory CallAnswer.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CallAnswer()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CallAnswer',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: CallAnswer.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'callId')
    ..aOS(2, _omitFieldNames ? '' : 'sdp')
    ..aOB(3, _omitFieldNames ? '' : 'accepted')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CallAnswer clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CallAnswer copyWith(void Function(CallAnswer) updates) =>
      super.copyWith((message) => updates(message as CallAnswer)) as CallAnswer;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CallAnswer() / CallAnswer.new instead')
  static CallAnswer create() => CallAnswer._();
  static $pb.GeneratedMessage $_createMessage() => CallAnswer._();
  @$core.override
  CallAnswer createEmptyInstance() => CallAnswer._();
  @$core.pragma('dart2js:noInline')
  static CallAnswer getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CallAnswer>(CallAnswer.$_createMessage);
  static CallAnswer? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get callId => $_getSZ(0);
  @$pb.TagNumber(1)
  set callId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCallId() => $_has(0);
  @$pb.TagNumber(1)
  void clearCallId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get sdp => $_getSZ(1);
  @$pb.TagNumber(2)
  set sdp($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSdp() => $_has(1);
  @$pb.TagNumber(2)
  void clearSdp() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.bool get accepted => $_getBF(2);
  @$pb.TagNumber(3)
  set accepted($core.bool value) => $_setBool(2, value);
  @$pb.TagNumber(3)
  $core.bool hasAccepted() => $_has(2);
  @$pb.TagNumber(3)
  void clearAccepted() => $_clearField(3);
}

class CallCandidate extends $pb.GeneratedMessage {
  factory CallCandidate({
    $core.String? callId,
    $core.String? candidate,
    $core.String? sdpMid,
    $core.int? sdpMlineIndex,
  }) {
    final result = CallCandidate._();
    if (callId != null) result.callId = callId;
    if (candidate != null) result.candidate = candidate;
    if (sdpMid != null) result.sdpMid = sdpMid;
    if (sdpMlineIndex != null) result.sdpMlineIndex = sdpMlineIndex;
    return result;
  }

  CallCandidate._();

  factory CallCandidate.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CallCandidate()..mergeFromBuffer(data, registry);
  factory CallCandidate.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CallCandidate()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CallCandidate',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: CallCandidate.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'callId')
    ..aOS(2, _omitFieldNames ? '' : 'candidate')
    ..aOS(3, _omitFieldNames ? '' : 'sdpMid')
    ..aI(4, _omitFieldNames ? '' : 'sdpMlineIndex')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CallCandidate clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CallCandidate copyWith(void Function(CallCandidate) updates) =>
      super.copyWith((message) => updates(message as CallCandidate))
          as CallCandidate;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CallCandidate() / CallCandidate.new instead')
  static CallCandidate create() => CallCandidate._();
  static $pb.GeneratedMessage $_createMessage() => CallCandidate._();
  @$core.override
  CallCandidate createEmptyInstance() => CallCandidate._();
  @$core.pragma('dart2js:noInline')
  static CallCandidate getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<CallCandidate>(
          CallCandidate.$_createMessage);
  static CallCandidate? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get callId => $_getSZ(0);
  @$pb.TagNumber(1)
  set callId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCallId() => $_has(0);
  @$pb.TagNumber(1)
  void clearCallId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get candidate => $_getSZ(1);
  @$pb.TagNumber(2)
  set candidate($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCandidate() => $_has(1);
  @$pb.TagNumber(2)
  void clearCandidate() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get sdpMid => $_getSZ(2);
  @$pb.TagNumber(3)
  set sdpMid($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSdpMid() => $_has(2);
  @$pb.TagNumber(3)
  void clearSdpMid() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.int get sdpMlineIndex => $_getIZ(3);
  @$pb.TagNumber(4)
  set sdpMlineIndex($core.int value) => $_setSignedInt32(3, value);
  @$pb.TagNumber(4)
  $core.bool hasSdpMlineIndex() => $_has(3);
  @$pb.TagNumber(4)
  void clearSdpMlineIndex() => $_clearField(4);
}

class CallEnd extends $pb.GeneratedMessage {
  factory CallEnd({
    $core.String? callId,
    $core.String? reason,
  }) {
    final result = CallEnd._();
    if (callId != null) result.callId = callId;
    if (reason != null) result.reason = reason;
    return result;
  }

  CallEnd._();

  factory CallEnd.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CallEnd()..mergeFromBuffer(data, registry);
  factory CallEnd.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CallEnd()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CallEnd',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: CallEnd.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'callId')
    ..aOS(2, _omitFieldNames ? '' : 'reason')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CallEnd clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CallEnd copyWith(void Function(CallEnd) updates) =>
      super.copyWith((message) => updates(message as CallEnd)) as CallEnd;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CallEnd() / CallEnd.new instead')
  static CallEnd create() => CallEnd._();
  static $pb.GeneratedMessage $_createMessage() => CallEnd._();
  @$core.override
  CallEnd createEmptyInstance() => CallEnd._();
  @$core.pragma('dart2js:noInline')
  static CallEnd getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CallEnd>(CallEnd.$_createMessage);
  static CallEnd? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get callId => $_getSZ(0);
  @$pb.TagNumber(1)
  set callId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCallId() => $_has(0);
  @$pb.TagNumber(1)
  void clearCallId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get reason => $_getSZ(1);
  @$pb.TagNumber(2)
  set reason($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasReason() => $_has(1);
  @$pb.TagNumber(2)
  void clearReason() => $_clearField(2);
}

/// 外部传输链路(WebRTC DataChannel 等)的第一个信封:
/// 携带设备 ID + 配对令牌,等价于 gRPC 元数据鉴权。校验不过立即断链。
class LinkAuth extends $pb.GeneratedMessage {
  factory LinkAuth({
    $core.String? deviceId,
    $core.String? token,
  }) {
    final result = LinkAuth._();
    if (deviceId != null) result.deviceId = deviceId;
    if (token != null) result.token = token;
    return result;
  }

  LinkAuth._();

  factory LinkAuth.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinkAuth()..mergeFromBuffer(data, registry);
  factory LinkAuth.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinkAuth()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LinkAuth',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: LinkAuth.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..aOS(2, _omitFieldNames ? '' : 'token')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinkAuth clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinkAuth copyWith(void Function(LinkAuth) updates) =>
      super.copyWith((message) => updates(message as LinkAuth)) as LinkAuth;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LinkAuth() / LinkAuth.new instead')
  static LinkAuth create() => LinkAuth._();
  static $pb.GeneratedMessage $_createMessage() => LinkAuth._();
  @$core.override
  LinkAuth createEmptyInstance() => LinkAuth._();
  @$core.pragma('dart2js:noInline')
  static LinkAuth getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LinkAuth>(LinkAuth.$_createMessage);
  static LinkAuth? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get token => $_getSZ(1);
  @$pb.TagNumber(2)
  set token($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasToken() => $_has(1);
  @$pb.TagNumber(2)
  void clearToken() => $_clearField(2);
}

/// 信封式文件拉取请求(当对端无 gRPC 可达地址时使用,如 WebRTC 链路)。
class FileFetchRequest extends $pb.GeneratedMessage {
  factory FileFetchRequest({
    $core.String? fileId,
    $fixnum.Int64? offset,
    $core.int? attempt,
  }) {
    final result = FileFetchRequest._();
    if (fileId != null) result.fileId = fileId;
    if (offset != null) result.offset = offset;
    if (attempt != null) result.attempt = attempt;
    return result;
  }

  FileFetchRequest._();

  factory FileFetchRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileFetchRequest()..mergeFromBuffer(data, registry);
  factory FileFetchRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileFetchRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileFetchRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: FileFetchRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'fileId')
    ..aInt64(2, _omitFieldNames ? '' : 'offset')
    ..aI(3, _omitFieldNames ? '' : 'attempt', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileFetchRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileFetchRequest copyWith(void Function(FileFetchRequest) updates) =>
      super.copyWith((message) => updates(message as FileFetchRequest))
          as FileFetchRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileFetchRequest() / FileFetchRequest.new instead')
  static FileFetchRequest create() => FileFetchRequest._();
  static $pb.GeneratedMessage $_createMessage() => FileFetchRequest._();
  @$core.override
  FileFetchRequest createEmptyInstance() => FileFetchRequest._();
  @$core.pragma('dart2js:noInline')
  static FileFetchRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<FileFetchRequest>(
          FileFetchRequest.$_createMessage);
  static FileFetchRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get fileId => $_getSZ(0);
  @$pb.TagNumber(1)
  set fileId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFileId() => $_has(0);
  @$pb.TagNumber(1)
  void clearFileId() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get offset => $_getI64(1);
  @$pb.TagNumber(2)
  set offset($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOffset() => $_has(1);
  @$pb.TagNumber(2)
  void clearOffset() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get attempt => $_getIZ(2);
  @$pb.TagNumber(3)
  set attempt($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasAttempt() => $_has(2);
  @$pb.TagNumber(3)
  void clearAttempt() => $_clearField(3);
}

/// 信封式文件数据帧。单帧 ≤ 64 KiB(WebRTC DataChannel 安全消息尺寸)。
class FileData extends $pb.GeneratedMessage {
  factory FileData({
    $core.String? fileId,
    $fixnum.Int64? offset,
    $core.List<$core.int>? data,
    $core.bool? last,
    $core.int? attempt,
  }) {
    final result = FileData._();
    if (fileId != null) result.fileId = fileId;
    if (offset != null) result.offset = offset;
    if (data != null) result.data = data;
    if (last != null) result.last = last;
    if (attempt != null) result.attempt = attempt;
    return result;
  }

  FileData._();

  factory FileData.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileData()..mergeFromBuffer(data, registry);
  factory FileData.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileData()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileData',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: FileData.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'fileId')
    ..aInt64(2, _omitFieldNames ? '' : 'offset')
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'data', $pb.PbFieldType.OY)
    ..aOB(4, _omitFieldNames ? '' : 'last')
    ..aI(5, _omitFieldNames ? '' : 'attempt', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileData clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileData copyWith(void Function(FileData) updates) =>
      super.copyWith((message) => updates(message as FileData)) as FileData;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileData() / FileData.new instead')
  static FileData create() => FileData._();
  static $pb.GeneratedMessage $_createMessage() => FileData._();
  @$core.override
  FileData createEmptyInstance() => FileData._();
  @$core.pragma('dart2js:noInline')
  static FileData getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FileData>(FileData.$_createMessage);
  static FileData? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get fileId => $_getSZ(0);
  @$pb.TagNumber(1)
  set fileId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFileId() => $_has(0);
  @$pb.TagNumber(1)
  void clearFileId() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get offset => $_getI64(1);
  @$pb.TagNumber(2)
  set offset($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOffset() => $_has(1);
  @$pb.TagNumber(2)
  void clearOffset() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.List<$core.int> get data => $_getN(2);
  @$pb.TagNumber(3)
  set data($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasData() => $_has(2);
  @$pb.TagNumber(3)
  void clearData() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.bool get last => $_getBF(3);
  @$pb.TagNumber(4)
  set last($core.bool value) => $_setBool(3, value);
  @$pb.TagNumber(4)
  $core.bool hasLast() => $_has(3);
  @$pb.TagNumber(4)
  void clearLast() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.int get attempt => $_getIZ(4);
  @$pb.TagNumber(5)
  set attempt($core.int value) => $_setUnsignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasAttempt() => $_has(4);
  @$pb.TagNumber(5)
  void clearAttempt() => $_clearField(5);
}

/// 连接建立后的第一个信封:告知对方"我已经应用到你的第 N 条 op",
/// 对方据此从 ops 表补发 (N, +∞) 的全部操作,实现断线重连最终一致。
class Hello extends $pb.GeneratedMessage {
  factory Hello({
    $fixnum.Int64? appliedPeerSeq,
    $fixnum.Int64? epoch,
  }) {
    final result = Hello._();
    if (appliedPeerSeq != null) result.appliedPeerSeq = appliedPeerSeq;
    if (epoch != null) result.epoch = epoch;
    return result;
  }

  Hello._();

  factory Hello.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Hello()..mergeFromBuffer(data, registry);
  factory Hello.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Hello()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Hello',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: Hello.$_createMessage)
    ..aInt64(1, _omitFieldNames ? '' : 'appliedPeerSeq')
    ..aInt64(2, _omitFieldNames ? '' : 'epoch')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Hello clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Hello copyWith(void Function(Hello) updates) =>
      super.copyWith((message) => updates(message as Hello)) as Hello;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Hello() / Hello.new instead')
  static Hello create() => Hello._();
  static $pb.GeneratedMessage $_createMessage() => Hello._();
  @$core.override
  Hello createEmptyInstance() => Hello._();
  @$core.pragma('dart2js:noInline')
  static Hello getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Hello>(Hello.$_createMessage);
  static Hello? _defaultInstance;

  @$pb.TagNumber(1)
  $fixnum.Int64 get appliedPeerSeq => $_getI64(0);
  @$pb.TagNumber(1)
  set appliedPeerSeq($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAppliedPeerSeq() => $_has(0);
  @$pb.TagNumber(1)
  void clearAppliedPeerSeq() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get epoch => $_getI64(1);
  @$pb.TagNumber(2)
  set epoch($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasEpoch() => $_has(1);
  @$pb.TagNumber(2)
  void clearEpoch() => $_clearField(2);
}

/// 聊天消息。两端以 msg_id 为准各自落库,内容字节级一致。
class ChatMessage extends $pb.GeneratedMessage {
  factory ChatMessage({
    $core.String? msgId,
    $fixnum.Int64? opSeq,
    $fixnum.Int64? lamport,
    $fixnum.Int64? createdAtMs,
    $core.int? kind,
    $core.String? text,
    $core.String? fileId,
    $core.String? fileName,
    $fixnum.Int64? fileSize,
    $core.String? fileSha256,
    $core.String? convPeer,
    $core.String? sender,
    $core.String? groupId,
    $core.int? durationMs,
    $core.bool? read,
    $core.String? entities,
    $core.int? expireAfterSec,
    $core.String? albumId,
    $core.bool? spoiler,
    $core.bool? edited,
  }) {
    final result = ChatMessage._();
    if (msgId != null) result.msgId = msgId;
    if (opSeq != null) result.opSeq = opSeq;
    if (lamport != null) result.lamport = lamport;
    if (createdAtMs != null) result.createdAtMs = createdAtMs;
    if (kind != null) result.kind = kind;
    if (text != null) result.text = text;
    if (fileId != null) result.fileId = fileId;
    if (fileName != null) result.fileName = fileName;
    if (fileSize != null) result.fileSize = fileSize;
    if (fileSha256 != null) result.fileSha256 = fileSha256;
    if (convPeer != null) result.convPeer = convPeer;
    if (sender != null) result.sender = sender;
    if (groupId != null) result.groupId = groupId;
    if (durationMs != null) result.durationMs = durationMs;
    if (read != null) result.read = read;
    if (entities != null) result.entities = entities;
    if (expireAfterSec != null) result.expireAfterSec = expireAfterSec;
    if (albumId != null) result.albumId = albumId;
    if (spoiler != null) result.spoiler = spoiler;
    if (edited != null) result.edited = edited;
    return result;
  }

  ChatMessage._();

  factory ChatMessage.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChatMessage()..mergeFromBuffer(data, registry);
  factory ChatMessage.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChatMessage()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ChatMessage',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: ChatMessage.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'msgId')
    ..aInt64(2, _omitFieldNames ? '' : 'opSeq')
    ..aInt64(3, _omitFieldNames ? '' : 'lamport')
    ..aInt64(4, _omitFieldNames ? '' : 'createdAtMs')
    ..aI(5, _omitFieldNames ? '' : 'kind')
    ..aOS(6, _omitFieldNames ? '' : 'text')
    ..aOS(7, _omitFieldNames ? '' : 'fileId')
    ..aOS(8, _omitFieldNames ? '' : 'fileName')
    ..aInt64(9, _omitFieldNames ? '' : 'fileSize')
    ..aOS(10, _omitFieldNames ? '' : 'fileSha256')
    ..aOS(11, _omitFieldNames ? '' : 'convPeer')
    ..aOS(12, _omitFieldNames ? '' : 'sender')
    ..aOS(13, _omitFieldNames ? '' : 'groupId')
    ..aI(14, _omitFieldNames ? '' : 'durationMs')
    ..aOB(15, _omitFieldNames ? '' : 'read')
    ..aOS(16, _omitFieldNames ? '' : 'entities')
    ..aI(17, _omitFieldNames ? '' : 'expireAfterSec')
    ..aOS(18, _omitFieldNames ? '' : 'albumId')
    ..aOB(19, _omitFieldNames ? '' : 'spoiler')
    ..aOB(20, _omitFieldNames ? '' : 'edited')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChatMessage clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChatMessage copyWith(void Function(ChatMessage) updates) =>
      super.copyWith((message) => updates(message as ChatMessage))
          as ChatMessage;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ChatMessage() / ChatMessage.new instead')
  static ChatMessage create() => ChatMessage._();
  static $pb.GeneratedMessage $_createMessage() => ChatMessage._();
  @$core.override
  ChatMessage createEmptyInstance() => ChatMessage._();
  @$core.pragma('dart2js:noInline')
  static ChatMessage getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ChatMessage>(
          ChatMessage.$_createMessage);
  static ChatMessage? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get msgId => $_getSZ(0);
  @$pb.TagNumber(1)
  set msgId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMsgId() => $_has(0);
  @$pb.TagNumber(1)
  void clearMsgId() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get opSeq => $_getI64(1);
  @$pb.TagNumber(2)
  set opSeq($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOpSeq() => $_has(1);
  @$pb.TagNumber(2)
  void clearOpSeq() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get lamport => $_getI64(2);
  @$pb.TagNumber(3)
  set lamport($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasLamport() => $_has(2);
  @$pb.TagNumber(3)
  void clearLamport() => $_clearField(3);

  @$pb.TagNumber(4)
  $fixnum.Int64 get createdAtMs => $_getI64(3);
  @$pb.TagNumber(4)
  set createdAtMs($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasCreatedAtMs() => $_has(3);
  @$pb.TagNumber(4)
  void clearCreatedAtMs() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.int get kind => $_getIZ(4);
  @$pb.TagNumber(5)
  set kind($core.int value) => $_setSignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasKind() => $_has(4);
  @$pb.TagNumber(5)
  void clearKind() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.String get text => $_getSZ(5);
  @$pb.TagNumber(6)
  set text($core.String value) => $_setString(5, value);
  @$pb.TagNumber(6)
  $core.bool hasText() => $_has(5);
  @$pb.TagNumber(6)
  void clearText() => $_clearField(6);

  @$pb.TagNumber(7)
  $core.String get fileId => $_getSZ(6);
  @$pb.TagNumber(7)
  set fileId($core.String value) => $_setString(6, value);
  @$pb.TagNumber(7)
  $core.bool hasFileId() => $_has(6);
  @$pb.TagNumber(7)
  void clearFileId() => $_clearField(7);

  @$pb.TagNumber(8)
  $core.String get fileName => $_getSZ(7);
  @$pb.TagNumber(8)
  set fileName($core.String value) => $_setString(7, value);
  @$pb.TagNumber(8)
  $core.bool hasFileName() => $_has(7);
  @$pb.TagNumber(8)
  void clearFileName() => $_clearField(8);

  @$pb.TagNumber(9)
  $fixnum.Int64 get fileSize => $_getI64(8);
  @$pb.TagNumber(9)
  set fileSize($fixnum.Int64 value) => $_setInt64(8, value);
  @$pb.TagNumber(9)
  $core.bool hasFileSize() => $_has(8);
  @$pb.TagNumber(9)
  void clearFileSize() => $_clearField(9);

  @$pb.TagNumber(10)
  $core.String get fileSha256 => $_getSZ(9);
  @$pb.TagNumber(10)
  set fileSha256($core.String value) => $_setString(9, value);
  @$pb.TagNumber(10)
  $core.bool hasFileSha256() => $_has(9);
  @$pb.TagNumber(10)
  void clearFileSha256() => $_clearField(10);

  @$pb.TagNumber(11)
  $core.String get convPeer => $_getSZ(10);
  @$pb.TagNumber(11)
  set convPeer($core.String value) => $_setString(10, value);
  @$pb.TagNumber(11)
  $core.bool hasConvPeer() => $_has(10);
  @$pb.TagNumber(11)
  void clearConvPeer() => $_clearField(11);

  /// (空=普通消息;非空=发送方自己的其他设备转发来的镜像)
  @$pb.TagNumber(12)
  $core.String get sender => $_getSZ(11);
  @$pb.TagNumber(12)
  set sender($core.String value) => $_setString(11, value);
  @$pb.TagNumber(12)
  $core.bool hasSender() => $_has(11);
  @$pb.TagNumber(12)
  void clearSender() => $_clearField(12);

  @$pb.TagNumber(13)
  $core.String get groupId => $_getSZ(12);
  @$pb.TagNumber(13)
  set groupId($core.String value) => $_setString(12, value);
  @$pb.TagNumber(13)
  $core.bool hasGroupId() => $_has(12);
  @$pb.TagNumber(13)
  void clearGroupId() => $_clearField(13);

  @$pb.TagNumber(14)
  $core.int get durationMs => $_getIZ(13);
  @$pb.TagNumber(14)
  set durationMs($core.int value) => $_setSignedInt32(13, value);
  @$pb.TagNumber(14)
  $core.bool hasDurationMs() => $_has(13);
  @$pb.TagNumber(14)
  void clearDurationMs() => $_clearField(14);

  @$pb.TagNumber(15)
  $core.bool get read => $_getBF(14);
  @$pb.TagNumber(15)
  set read($core.bool value) => $_setBool(14, value);
  @$pb.TagNumber(15)
  $core.bool hasRead() => $_has(14);
  @$pb.TagNumber(15)
  void clearRead() => $_clearField(15);

  @$pb.TagNumber(16)
  $core.String get entities => $_getSZ(15);
  @$pb.TagNumber(16)
  set entities($core.String value) => $_setString(15, value);
  @$pb.TagNumber(16)
  $core.bool hasEntities() => $_has(15);
  @$pb.TagNumber(16)
  void clearEntities() => $_clearField(16);

  @$pb.TagNumber(17)
  $core.int get expireAfterSec => $_getIZ(16);
  @$pb.TagNumber(17)
  set expireAfterSec($core.int value) => $_setSignedInt32(16, value);
  @$pb.TagNumber(17)
  $core.bool hasExpireAfterSec() => $_has(16);
  @$pb.TagNumber(17)
  void clearExpireAfterSec() => $_clearField(17);

  @$pb.TagNumber(18)
  $core.String get albumId => $_getSZ(17);
  @$pb.TagNumber(18)
  set albumId($core.String value) => $_setString(17, value);
  @$pb.TagNumber(18)
  $core.bool hasAlbumId() => $_has(17);
  @$pb.TagNumber(18)
  void clearAlbumId() => $_clearField(18);

  @$pb.TagNumber(19)
  $core.bool get spoiler => $_getBF(18);
  @$pb.TagNumber(19)
  set spoiler($core.bool value) => $_setBool(18, value);
  @$pb.TagNumber(19)
  $core.bool hasSpoiler() => $_has(18);
  @$pb.TagNumber(19)
  void clearSpoiler() => $_clearField(19);

  @$pb.TagNumber(20)
  $core.bool get edited => $_getBF(19);
  @$pb.TagNumber(20)
  set edited($core.bool value) => $_setBool(19, value);
  @$pb.TagNumber(20)
  $core.bool hasEdited() => $_has(19);
  @$pb.TagNumber(20)
  void clearEdited() => $_clearField(20);
}

/// 删除操作(墓碑)。Telegram 模式:一端删除,另一端同步硬删除。
/// 对端不在线时本操作留在 ops 表,重连后补发。
class ChatDeleted extends $pb.GeneratedMessage {
  factory ChatDeleted({
    $fixnum.Int64? opSeq,
    $core.Iterable<$core.String>? msgIds,
    $core.bool? clearAll,
    $core.String? convPeer,
    $core.String? groupId,
  }) {
    final result = ChatDeleted._();
    if (opSeq != null) result.opSeq = opSeq;
    if (msgIds != null) result.msgIds.addAll(msgIds);
    if (clearAll != null) result.clearAll = clearAll;
    if (convPeer != null) result.convPeer = convPeer;
    if (groupId != null) result.groupId = groupId;
    return result;
  }

  ChatDeleted._();

  factory ChatDeleted.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChatDeleted()..mergeFromBuffer(data, registry);
  factory ChatDeleted.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChatDeleted()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ChatDeleted',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: ChatDeleted.$_createMessage)
    ..aInt64(1, _omitFieldNames ? '' : 'opSeq')
    ..pPS(2, _omitFieldNames ? '' : 'msgIds')
    ..aOB(3, _omitFieldNames ? '' : 'clearAll')
    ..aOS(4, _omitFieldNames ? '' : 'convPeer')
    ..aOS(5, _omitFieldNames ? '' : 'groupId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChatDeleted clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChatDeleted copyWith(void Function(ChatDeleted) updates) =>
      super.copyWith((message) => updates(message as ChatDeleted))
          as ChatDeleted;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ChatDeleted() / ChatDeleted.new instead')
  static ChatDeleted create() => ChatDeleted._();
  static $pb.GeneratedMessage $_createMessage() => ChatDeleted._();
  @$core.override
  ChatDeleted createEmptyInstance() => ChatDeleted._();
  @$core.pragma('dart2js:noInline')
  static ChatDeleted getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ChatDeleted>(
          ChatDeleted.$_createMessage);
  static ChatDeleted? _defaultInstance;

  @$pb.TagNumber(1)
  $fixnum.Int64 get opSeq => $_getI64(0);
  @$pb.TagNumber(1)
  set opSeq($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOpSeq() => $_has(0);
  @$pb.TagNumber(1)
  void clearOpSeq() => $_clearField(1);

  @$pb.TagNumber(2)
  $pb.PbList<$core.String> get msgIds => $_getList(1);

  @$pb.TagNumber(3)
  $core.bool get clearAll => $_getBF(2);
  @$pb.TagNumber(3)
  set clearAll($core.bool value) => $_setBool(2, value);
  @$pb.TagNumber(3)
  $core.bool hasClearAll() => $_has(2);
  @$pb.TagNumber(3)
  void clearClearAll() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get convPeer => $_getSZ(3);
  @$pb.TagNumber(4)
  set convPeer($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasConvPeer() => $_has(3);
  @$pb.TagNumber(4)
  void clearConvPeer() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get groupId => $_getSZ(4);
  @$pb.TagNumber(5)
  set groupId($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasGroupId() => $_has(4);
  @$pb.TagNumber(5)
  void clearGroupId() => $_clearField(5);
}

/// 剪贴板同步(小文本直接走消息通道;图片等大内容走文件通道)。
class ClipboardSync extends $pb.GeneratedMessage {
  factory ClipboardSync({
    $core.String? text,
    $fixnum.Int64? atMs,
  }) {
    final result = ClipboardSync._();
    if (text != null) result.text = text;
    if (atMs != null) result.atMs = atMs;
    return result;
  }

  ClipboardSync._();

  factory ClipboardSync.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClipboardSync()..mergeFromBuffer(data, registry);
  factory ClipboardSync.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ClipboardSync()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ClipboardSync',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: ClipboardSync.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'text')
    ..aInt64(2, _omitFieldNames ? '' : 'atMs')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClipboardSync clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ClipboardSync copyWith(void Function(ClipboardSync) updates) =>
      super.copyWith((message) => updates(message as ClipboardSync))
          as ClipboardSync;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ClipboardSync() / ClipboardSync.new instead')
  static ClipboardSync create() => ClipboardSync._();
  static $pb.GeneratedMessage $_createMessage() => ClipboardSync._();
  @$core.override
  ClipboardSync createEmptyInstance() => ClipboardSync._();
  @$core.pragma('dart2js:noInline')
  static ClipboardSync getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ClipboardSync>(
          ClipboardSync.$_createMessage);
  static ClipboardSync? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get text => $_getSZ(0);
  @$pb.TagNumber(1)
  set text($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasText() => $_has(0);
  @$pb.TagNumber(1)
  void clearText() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get atMs => $_getI64(1);
  @$pb.TagNumber(2)
  set atMs($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasAtMs() => $_has(1);
  @$pb.TagNumber(2)
  void clearAtMs() => $_clearField(2);
}

/// 文件传输协商:先发 Offer,对端回应 Answer(可带 offset 实现断点续传),
/// 同意后发送方另起 TransferService.SendFile 流传输数据。
class FileOffer extends $pb.GeneratedMessage {
  factory FileOffer({
    $core.String? fileId,
    $core.String? name,
    $fixnum.Int64? size,
    $core.String? sha256Hex,
    $core.String? mime,
  }) {
    final result = FileOffer._();
    if (fileId != null) result.fileId = fileId;
    if (name != null) result.name = name;
    if (size != null) result.size = size;
    if (sha256Hex != null) result.sha256Hex = sha256Hex;
    if (mime != null) result.mime = mime;
    return result;
  }

  FileOffer._();

  factory FileOffer.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileOffer()..mergeFromBuffer(data, registry);
  factory FileOffer.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileOffer()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileOffer',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: FileOffer.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'fileId')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..aInt64(3, _omitFieldNames ? '' : 'size')
    ..aOS(4, _omitFieldNames ? '' : 'sha256Hex')
    ..aOS(5, _omitFieldNames ? '' : 'mime')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileOffer clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileOffer copyWith(void Function(FileOffer) updates) =>
      super.copyWith((message) => updates(message as FileOffer)) as FileOffer;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileOffer() / FileOffer.new instead')
  static FileOffer create() => FileOffer._();
  static $pb.GeneratedMessage $_createMessage() => FileOffer._();
  @$core.override
  FileOffer createEmptyInstance() => FileOffer._();
  @$core.pragma('dart2js:noInline')
  static FileOffer getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FileOffer>(FileOffer.$_createMessage);
  static FileOffer? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get fileId => $_getSZ(0);
  @$pb.TagNumber(1)
  set fileId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFileId() => $_has(0);
  @$pb.TagNumber(1)
  void clearFileId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get size => $_getI64(2);
  @$pb.TagNumber(3)
  set size($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSize() => $_has(2);
  @$pb.TagNumber(3)
  void clearSize() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get sha256Hex => $_getSZ(3);
  @$pb.TagNumber(4)
  set sha256Hex($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasSha256Hex() => $_has(3);
  @$pb.TagNumber(4)
  void clearSha256Hex() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get mime => $_getSZ(4);
  @$pb.TagNumber(5)
  set mime($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasMime() => $_has(4);
  @$pb.TagNumber(5)
  void clearMime() => $_clearField(5);
}

class FileAnswer extends $pb.GeneratedMessage {
  factory FileAnswer({
    $core.String? fileId,
    $core.bool? accept,
    $fixnum.Int64? offset,
  }) {
    final result = FileAnswer._();
    if (fileId != null) result.fileId = fileId;
    if (accept != null) result.accept = accept;
    if (offset != null) result.offset = offset;
    return result;
  }

  FileAnswer._();

  factory FileAnswer.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileAnswer()..mergeFromBuffer(data, registry);
  factory FileAnswer.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileAnswer()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileAnswer',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: FileAnswer.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'fileId')
    ..aOB(2, _omitFieldNames ? '' : 'accept')
    ..aInt64(3, _omitFieldNames ? '' : 'offset')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileAnswer clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileAnswer copyWith(void Function(FileAnswer) updates) =>
      super.copyWith((message) => updates(message as FileAnswer)) as FileAnswer;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileAnswer() / FileAnswer.new instead')
  static FileAnswer create() => FileAnswer._();
  static $pb.GeneratedMessage $_createMessage() => FileAnswer._();
  @$core.override
  FileAnswer createEmptyInstance() => FileAnswer._();
  @$core.pragma('dart2js:noInline')
  static FileAnswer getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FileAnswer>(FileAnswer.$_createMessage);
  static FileAnswer? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get fileId => $_getSZ(0);
  @$pb.TagNumber(1)
  set fileId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFileId() => $_has(0);
  @$pb.TagNumber(1)
  void clearFileId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.bool get accept => $_getBF(1);
  @$pb.TagNumber(2)
  set accept($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasAccept() => $_has(1);
  @$pb.TagNumber(2)
  void clearAccept() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get offset => $_getI64(2);
  @$pb.TagNumber(3)
  set offset($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasOffset() => $_has(2);
  @$pb.TagNumber(3)
  void clearOffset() => $_clearField(3);
}

class FileCancel extends $pb.GeneratedMessage {
  factory FileCancel({
    $core.String? fileId,
    $core.String? reason,
  }) {
    final result = FileCancel._();
    if (fileId != null) result.fileId = fileId;
    if (reason != null) result.reason = reason;
    return result;
  }

  FileCancel._();

  factory FileCancel.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileCancel()..mergeFromBuffer(data, registry);
  factory FileCancel.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileCancel()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileCancel',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: FileCancel.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'fileId')
    ..aOS(2, _omitFieldNames ? '' : 'reason')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileCancel clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileCancel copyWith(void Function(FileCancel) updates) =>
      super.copyWith((message) => updates(message as FileCancel)) as FileCancel;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileCancel() / FileCancel.new instead')
  static FileCancel create() => FileCancel._();
  static $pb.GeneratedMessage $_createMessage() => FileCancel._();
  @$core.override
  FileCancel createEmptyInstance() => FileCancel._();
  @$core.pragma('dart2js:noInline')
  static FileCancel getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FileCancel>(FileCancel.$_createMessage);
  static FileCancel? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get fileId => $_getSZ(0);
  @$pb.TagNumber(1)
  set fileId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFileId() => $_has(0);
  @$pb.TagNumber(1)
  void clearFileId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get reason => $_getSZ(1);
  @$pb.TagNumber(2)
  set reason($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasReason() => $_has(1);
  @$pb.TagNumber(2)
  void clearReason() => $_clearField(2);
}

/// 应用回执:告知对方哪些信封已落库、对方 op 已应用到第几条(用于 ops 表压缩)。
class SyncAck extends $pb.GeneratedMessage {
  factory SyncAck({
    $core.Iterable<$core.String>? envelopeIds,
    $fixnum.Int64? appliedPeerSeq,
  }) {
    final result = SyncAck._();
    if (envelopeIds != null) result.envelopeIds.addAll(envelopeIds);
    if (appliedPeerSeq != null) result.appliedPeerSeq = appliedPeerSeq;
    return result;
  }

  SyncAck._();

  factory SyncAck.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncAck()..mergeFromBuffer(data, registry);
  factory SyncAck.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncAck()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncAck',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: SyncAck.$_createMessage)
    ..pPS(1, _omitFieldNames ? '' : 'envelopeIds')
    ..aInt64(2, _omitFieldNames ? '' : 'appliedPeerSeq')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncAck clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncAck copyWith(void Function(SyncAck) updates) =>
      super.copyWith((message) => updates(message as SyncAck)) as SyncAck;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncAck() / SyncAck.new instead')
  static SyncAck create() => SyncAck._();
  static $pb.GeneratedMessage $_createMessage() => SyncAck._();
  @$core.override
  SyncAck createEmptyInstance() => SyncAck._();
  @$core.pragma('dart2js:noInline')
  static SyncAck getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SyncAck>(SyncAck.$_createMessage);
  static SyncAck? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<$core.String> get envelopeIds => $_getList(0);

  @$pb.TagNumber(2)
  $fixnum.Int64 get appliedPeerSeq => $_getI64(1);
  @$pb.TagNumber(2)
  set appliedPeerSeq($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasAppliedPeerSeq() => $_has(1);
  @$pb.TagNumber(2)
  void clearAppliedPeerSeq() => $_clearField(2);
}

class Heartbeat extends $pb.GeneratedMessage {
  factory Heartbeat({
    $fixnum.Int64? atMs,
    $core.bool? reply,
  }) {
    final result = Heartbeat._();
    if (atMs != null) result.atMs = atMs;
    if (reply != null) result.reply = reply;
    return result;
  }

  Heartbeat._();

  factory Heartbeat.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Heartbeat()..mergeFromBuffer(data, registry);
  factory Heartbeat.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Heartbeat()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Heartbeat',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: Heartbeat.$_createMessage)
    ..aInt64(1, _omitFieldNames ? '' : 'atMs')
    ..aOB(2, _omitFieldNames ? '' : 'reply')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Heartbeat clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Heartbeat copyWith(void Function(Heartbeat) updates) =>
      super.copyWith((message) => updates(message as Heartbeat)) as Heartbeat;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Heartbeat() / Heartbeat.new instead')
  static Heartbeat create() => Heartbeat._();
  static $pb.GeneratedMessage $_createMessage() => Heartbeat._();
  @$core.override
  Heartbeat createEmptyInstance() => Heartbeat._();
  @$core.pragma('dart2js:noInline')
  static Heartbeat getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Heartbeat>(Heartbeat.$_createMessage);
  static Heartbeat? _defaultInstance;

  @$pb.TagNumber(1)
  $fixnum.Int64 get atMs => $_getI64(0);
  @$pb.TagNumber(1)
  set atMs($fixnum.Int64 value) => $_setInt64(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAtMs() => $_has(0);
  @$pb.TagNumber(1)
  void clearAtMs() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.bool get reply => $_getBF(1);
  @$pb.TagNumber(2)
  set reply($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasReply() => $_has(1);
  @$pb.TagNumber(2)
  void clearReply() => $_clearField(2);
}

enum FileChunk_Part { head, data, notSet }

class FileChunk extends $pb.GeneratedMessage {
  factory FileChunk({
    FileHead? head,
    $core.List<$core.int>? data,
  }) {
    final result = FileChunk._();
    if (head != null) result.head = head;
    if (data != null) result.data = data;
    return result;
  }

  FileChunk._();

  factory FileChunk.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileChunk()..mergeFromBuffer(data, registry);
  factory FileChunk.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileChunk()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, FileChunk_Part> _FileChunk_PartByTag = {
    1: FileChunk_Part.head,
    2: FileChunk_Part.data,
    0: FileChunk_Part.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileChunk',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: FileChunk.$_createMessage)
    ..oo(0, [1, 2])
    ..aOM<FileHead>(1, _omitFieldNames ? '' : 'head',
        subBuilder: FileHead.$_createMessage)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'data', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileChunk clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileChunk copyWith(void Function(FileChunk) updates) =>
      super.copyWith((message) => updates(message as FileChunk)) as FileChunk;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileChunk() / FileChunk.new instead')
  static FileChunk create() => FileChunk._();
  static $pb.GeneratedMessage $_createMessage() => FileChunk._();
  @$core.override
  FileChunk createEmptyInstance() => FileChunk._();
  @$core.pragma('dart2js:noInline')
  static FileChunk getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FileChunk>(FileChunk.$_createMessage);
  static FileChunk? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  FileChunk_Part whichPart() => _FileChunk_PartByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  void clearPart() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  FileHead get head => $_getN(0);
  @$pb.TagNumber(1)
  set head(FileHead value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasHead() => $_has(0);
  @$pb.TagNumber(1)
  void clearHead() => $_clearField(1);
  @$pb.TagNumber(1)
  FileHead ensureHead() => $_ensure(0);

  @$pb.TagNumber(2)
  $core.List<$core.int> get data => $_getN(1);
  @$pb.TagNumber(2)
  set data($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasData() => $_has(1);
  @$pb.TagNumber(2)
  void clearData() => $_clearField(2);
}

class FileHead extends $pb.GeneratedMessage {
  factory FileHead({
    $core.String? fileId,
    $core.String? name,
    $fixnum.Int64? offset,
    $fixnum.Int64? totalSize,
    $core.String? sha256Hex,
  }) {
    final result = FileHead._();
    if (fileId != null) result.fileId = fileId;
    if (name != null) result.name = name;
    if (offset != null) result.offset = offset;
    if (totalSize != null) result.totalSize = totalSize;
    if (sha256Hex != null) result.sha256Hex = sha256Hex;
    return result;
  }

  FileHead._();

  factory FileHead.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileHead()..mergeFromBuffer(data, registry);
  factory FileHead.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileHead()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileHead',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: FileHead.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'fileId')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..aInt64(3, _omitFieldNames ? '' : 'offset')
    ..aInt64(4, _omitFieldNames ? '' : 'totalSize')
    ..aOS(5, _omitFieldNames ? '' : 'sha256Hex')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileHead clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileHead copyWith(void Function(FileHead) updates) =>
      super.copyWith((message) => updates(message as FileHead)) as FileHead;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileHead() / FileHead.new instead')
  static FileHead create() => FileHead._();
  static $pb.GeneratedMessage $_createMessage() => FileHead._();
  @$core.override
  FileHead createEmptyInstance() => FileHead._();
  @$core.pragma('dart2js:noInline')
  static FileHead getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FileHead>(FileHead.$_createMessage);
  static FileHead? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get fileId => $_getSZ(0);
  @$pb.TagNumber(1)
  set fileId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFileId() => $_has(0);
  @$pb.TagNumber(1)
  void clearFileId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get offset => $_getI64(2);
  @$pb.TagNumber(3)
  set offset($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasOffset() => $_has(2);
  @$pb.TagNumber(3)
  void clearOffset() => $_clearField(3);

  @$pb.TagNumber(4)
  $fixnum.Int64 get totalSize => $_getI64(3);
  @$pb.TagNumber(4)
  set totalSize($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasTotalSize() => $_has(3);
  @$pb.TagNumber(4)
  void clearTotalSize() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get sha256Hex => $_getSZ(4);
  @$pb.TagNumber(5)
  set sha256Hex($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasSha256Hex() => $_has(4);
  @$pb.TagNumber(5)
  void clearSha256Hex() => $_clearField(5);
}

class FetchRequest extends $pb.GeneratedMessage {
  factory FetchRequest({
    $core.String? fileId,
    $fixnum.Int64? offset,
    $core.int? attempt,
  }) {
    final result = FetchRequest._();
    if (fileId != null) result.fileId = fileId;
    if (offset != null) result.offset = offset;
    if (attempt != null) result.attempt = attempt;
    return result;
  }

  FetchRequest._();

  factory FetchRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FetchRequest()..mergeFromBuffer(data, registry);
  factory FetchRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FetchRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FetchRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: FetchRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'fileId')
    ..aInt64(2, _omitFieldNames ? '' : 'offset')
    ..aI(3, _omitFieldNames ? '' : 'attempt', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FetchRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FetchRequest copyWith(void Function(FetchRequest) updates) =>
      super.copyWith((message) => updates(message as FetchRequest))
          as FetchRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FetchRequest() / FetchRequest.new instead')
  static FetchRequest create() => FetchRequest._();
  static $pb.GeneratedMessage $_createMessage() => FetchRequest._();
  @$core.override
  FetchRequest createEmptyInstance() => FetchRequest._();
  @$core.pragma('dart2js:noInline')
  static FetchRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<FetchRequest>(
          FetchRequest.$_createMessage);
  static FetchRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get fileId => $_getSZ(0);
  @$pb.TagNumber(1)
  set fileId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasFileId() => $_has(0);
  @$pb.TagNumber(1)
  void clearFileId() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get offset => $_getI64(1);
  @$pb.TagNumber(2)
  set offset($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOffset() => $_has(1);
  @$pb.TagNumber(2)
  void clearOffset() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get attempt => $_getIZ(2);
  @$pb.TagNumber(3)
  set attempt($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasAttempt() => $_has(2);
  @$pb.TagNumber(3)
  void clearAttempt() => $_clearField(3);
}

class FileResult extends $pb.GeneratedMessage {
  factory FileResult({
    $core.bool? ok,
    $fixnum.Int64? receivedBytes,
    $core.bool? sha256Ok,
    $core.String? message,
  }) {
    final result = FileResult._();
    if (ok != null) result.ok = ok;
    if (receivedBytes != null) result.receivedBytes = receivedBytes;
    if (sha256Ok != null) result.sha256Ok = sha256Ok;
    if (message != null) result.message = message;
    return result;
  }

  FileResult._();

  factory FileResult.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileResult()..mergeFromBuffer(data, registry);
  factory FileResult.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileResult()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileResult',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'littlelaw.v1'),
      createEmptyInstance: FileResult.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'ok')
    ..aInt64(2, _omitFieldNames ? '' : 'receivedBytes')
    ..aOB(3, _omitFieldNames ? '' : 'sha256Ok')
    ..aOS(4, _omitFieldNames ? '' : 'message')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileResult clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileResult copyWith(void Function(FileResult) updates) =>
      super.copyWith((message) => updates(message as FileResult)) as FileResult;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileResult() / FileResult.new instead')
  static FileResult create() => FileResult._();
  static $pb.GeneratedMessage $_createMessage() => FileResult._();
  @$core.override
  FileResult createEmptyInstance() => FileResult._();
  @$core.pragma('dart2js:noInline')
  static FileResult getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FileResult>(FileResult.$_createMessage);
  static FileResult? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get ok => $_getBF(0);
  @$pb.TagNumber(1)
  set ok($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOk() => $_has(0);
  @$pb.TagNumber(1)
  void clearOk() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get receivedBytes => $_getI64(1);
  @$pb.TagNumber(2)
  set receivedBytes($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasReceivedBytes() => $_has(1);
  @$pb.TagNumber(2)
  void clearReceivedBytes() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.bool get sha256Ok => $_getBF(2);
  @$pb.TagNumber(3)
  set sha256Ok($core.bool value) => $_setBool(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSha256Ok() => $_has(2);
  @$pb.TagNumber(3)
  void clearSha256Ok() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get message => $_getSZ(3);
  @$pb.TagNumber(4)
  set message($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasMessage() => $_has(3);
  @$pb.TagNumber(4)
  void clearMessage() => $_clearField(4);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
