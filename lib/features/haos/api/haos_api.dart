// HAOS REST 接口封装（对齐 Web 端 api.ts，前缀 /rest/api/v1/haos）。
import 'package:dio/dio.dart';

import 'package:musicflow_client/data/sources/subsonic_api_client.dart';

import '../models/haos_models.dart';

class HaosApiException implements Exception {
  HaosApiException({
    required this.statusCode,
    this.code = '',
    this.message = '',
    this.currentVersion,
  });

  final int statusCode;
  final String code;
  final String message;
  final int? currentVersion;

  bool get isDisabled => statusCode == 403 && code == 'HAOS_DISABLED';
  bool get isConflict => statusCode == 409;

  @override
  String toString() => 'HaosApiException($statusCode $code): $message';
}

class HaosApi {
  HaosApi(this._client);

  final SubsonicApiClient _client;

  static const String base = '/rest/api/v1/haos';

  Future<HaosStatus> fetchStatus() async {
    try {
      final data = await _client.getRaw('$base/status');
      return HaosStatus.fromJson(data);
    } catch (e) {
      throw _wrap(e);
    }
  }

  Future<HaosDashboardResponse> fetchDashboard() async {
    try {
      final data = await _client.getRaw('$base/dashboard');
      final map = data is Map ? data : const <String, dynamic>{};
      final version = map['version'] is num
          ? (map['version'] as num).toInt()
          : 0;
      return HaosDashboardResponse(
        version: version,
        dashboard: HaosDashboard.fromJson(map['dashboard']),
      );
    } catch (e) {
      throw _wrap(e);
    }
  }

  Future<int> putDashboard(int baseVersion, HaosDashboard dashboard) async {
    try {
      final data = await _client.putRaw(
        '$base/dashboard',
        data: <String, dynamic>{
          'baseVersion': baseVersion,
          'dashboard': dashboard.toJson(),
        },
      );
      final map = data is Map ? data : const <String, dynamic>{};
      final v = map['version'];
      return v is num ? v.toInt() : baseVersion + 1;
    } catch (e) {
      throw _wrap(e);
    }
  }

  Future<void> postEntityAction(
    String entityId,
    String action, [
    dynamic value,
  ]) async {
    try {
      final body = <String, dynamic>{'action': action};
      if (value != null) body['value'] = value;
      await _client.postRaw(
        '$base/entities/${Uri.encodeComponent(entityId)}/actions',
        data: body,
      );
    } catch (e) {
      throw _wrap(e);
    }
  }

  Future<void> postReconnect() async {
    try {
      await _client.postRaw('$base/reconnect');
    } catch (e) {
      throw _wrap(e);
    }
  }

  /// 保存当前用户自己的 HA 连接设置（令牌只提交后端，响应不含令牌）。
  Future<HaosStatus> saveUserConfig({
    required String haUrl,
    String? haToken,
    required bool allowSelfSigned,
  }) async {
    try {
      final data = await _client.putRaw(
        '$base/config',
        data: <String, dynamic>{
          'haUrl': haUrl,
          if (haToken != null && haToken.isNotEmpty) 'haToken': haToken,
          'allowSelfSigned': allowSelfSigned,
        },
      );
      return HaosStatus.fromJson(data);
    } catch (e) {
      throw _wrap(e);
    }
  }

  /// 清空当前用户的 HA 连接设置并断开。
  Future<HaosStatus> deleteUserConfig() async {
    try {
      final data = await _client.deleteRaw('$base/config');
      return HaosStatus.fromJson(data);
    } catch (e) {
      throw _wrap(e);
    }
  }

  /// 摄像头 HLS 代理入口路径（同源；通过 Authorization 头或 ?token= 鉴权）。
  static String cameraStreamPath(String entityId) =>
      '$base/camera/${Uri.encodeComponent(entityId)}/hls/master.m3u8';

  /// 摄像头单帧快照代理路径（对齐 HA 前端 hui-image.ts UPDATE_INTERVAL=10000）。
  /// [bust] 用于 10s 轮询时绕过 Flutter 图片缓存强制刷新。
  static String cameraSnapshotPath(String entityId, {int bust = 0}) {
    final path = '$base/camera/${Uri.encodeComponent(entityId)}/snapshot';
    return bust > 0 ? '$path?t=$bust' : path;
  }

  HaosApiException _wrap(Object e) {
    if (e is HaosApiException) return e;
    if (e is DioException) {
      final status = e.response?.statusCode ?? 0;
      final data = e.response?.data;
      var code = '';
      var message = '';
      int? currentVersion;
      if (data is Map) {
        if (data['code'] is String) code = data['code'] as String;
        if (data['error'] is String) message = data['error'] as String;
        if (message.isEmpty && data['message'] is String) {
          message = data['message'] as String;
        }
        final cv = data['currentVersion'];
        if (cv is num) currentVersion = cv.toInt();
      }
      if (message.isEmpty) {
        final m = e.message ?? '';
        message = m;
      }
      return HaosApiException(
        statusCode: status,
        code: code,
        message: message,
        currentVersion: currentVersion,
      );
    }
    return HaosApiException(statusCode: 0, message: '$e');
  }
}
