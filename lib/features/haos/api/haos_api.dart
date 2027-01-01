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

  // ---- 摄像头二期端点（能力/WebRTC 中继/MJPEG 兜底，对齐 Web 端 api.ts）----

  static String cameraCapabilitiesPath(String entityId) =>
      '$base/camera/${Uri.encodeComponent(entityId)}/capabilities';

  static String cameraWebRtcOfferPath(String entityId) =>
      '$base/camera/${Uri.encodeComponent(entityId)}/webrtc/offer';

  static String cameraWebRtcCandidatePath(String entityId) =>
      '$base/camera/${Uri.encodeComponent(entityId)}/webrtc/candidate';

  static String cameraWebRtcClientConfigPath(String entityId) =>
      '$base/camera/${Uri.encodeComponent(entityId)}/webrtc/client-config';

  static String cameraMjpegPath(String entityId) =>
      '$base/camera/${Uri.encodeComponent(entityId)}/mjpeg';

  /// 摄像头能力声明（frontend_stream_types 含 hls/web_rtc）。
  /// 失败由调用方按「仅 HLS」处理（对齐 Web 端 catch 兜底）。
  Future<List<String>> fetchCameraCapabilities(String entityId) async {
    try {
      final data = await _client.getRaw(cameraCapabilitiesPath(entityId));
      final map = data is Map ? data : const <String, dynamic>{};
      final types = map['frontend_stream_types'];
      return types is List
          ? types.whereType<String>().toList()
          : const <String>[];
    } catch (e) {
      throw _wrap(e);
    }
  }

  /// WebRTC 协商中继：offer SDP → {session_id, answer, candidates[]}。
  Future<Map<String, dynamic>?> postCameraWebRtcOffer(
    String entityId,
    String offerSdp,
  ) async {
    try {
      final data = await _client.postRaw(
        cameraWebRtcOfferPath(entityId),
        data: <String, dynamic>{'offer': offerSdp},
      );
      return data is Map ? Map<String, dynamic>.from(data) : null;
    } catch (e) {
      throw _wrap(e);
    }
  }

  /// trickle 候选中继：失败不抛（对齐 Web 端静默，ICE 有本地候选兜底）。
  Future<void> postCameraWebRtcCandidate(
    String entityId,
    String sessionId,
    Map<String, dynamic> candidate,
  ) async {
    try {
      await _client.postRaw(
        cameraWebRtcCandidatePath(entityId),
        data: <String, dynamic>{
          'session_id': sessionId,
          'candidate': candidate,
        },
      );
    } catch (_) {
      // 候选转发失败不打断播放：ICE 有本地候选兜底。
    }
  }

  /// WebRTC 客户端配置（ICE 服务器等）。失败返回 null（空配置直连）。
  Future<Map<String, dynamic>?> fetchCameraWebRtcClientConfig(
    String entityId,
  ) async {
    try {
      final data = await _client.getRaw(cameraWebRtcClientConfigPath(entityId));
      return data is Map ? Map<String, dynamic>.from(data) : null;
    } catch (_) {
      // 配置缺失不阻断升级：LAN 主机候选足够（对齐 Web 端与后端口径）。
      return null;
    }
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
