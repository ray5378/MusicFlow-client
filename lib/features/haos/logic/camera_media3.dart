import 'dart:async';

import 'package:flutter/services.dart';

/// Android 摄像头 media3(ExoPlayer) 播放器封装：单解码路径（对齐 HA 安卓官方客户端）。
///
/// 原生侧 [HaosCameraEngine]（android/app/src/main/kotlin/.../HaosCameraEngine.kt）
/// 逐项复刻 HA 官方 `ExoPlayerExt.initializePlayer`（setLiveMaxSpeed(8.0f) +
/// LoadControl(0, 30000, 0, 0)）与 `FrontendExoPlayerManager.playHls`
/// （stop → setMediaItem → playWhenReady → volume → prepare）。
///
/// 生命周期契约（与卡片门控同构）：
/// * [create] 创建即起播（原生 create+play 合一）；
/// * 事件经同一通道回推（`playerId` 标记），dispose 后到达的迟到事件直接丢弃；
/// * [dispose] 幂等；`MissingPluginException`（引擎已卸载）/`PlatformException`
///   均不抛出——原生侧 cleanUpFlutterEngine 已统一释放，清理失败不阻塞卡片。
///
/// 仅 Android 调用；桌面端走 media_kit（见 haos_camera.dart 平台分流）。
class HaosCameraMedia3Player {
  HaosCameraMedia3Player._(this.playerId, this.textureId);

  static const MethodChannel _channel = MethodChannel(
    'com.musicflow.app/haos_camera',
  );

  final int playerId;
  final int textureId;

  /// 首帧已渲染（对齐 media_kit 版 width>0 判就绪与 Web 端 first-frame 语义）。
  void Function()? onFirstFrame;

  /// 视频尺寸变化（宽高来自 ExoPlayer onVideoSizeChanged，用于纵横比）。
  void Function(int width, int height)? onVideoSize;

  /// 播放错误（media3 PlaybackException.errorCode + message 原样透传）。
  void Function(int errorCode, String message)? onError;

  static final Map<int, HaosCameraMedia3Player> _live =
      <int, HaosCameraMedia3Player>{};
  static bool _handlerInstalled = false;

  static void _ensureHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'event') return;
      final args = Map<Object?, Object?>.from(
        (call.arguments as Map<Object?, Object?>?) ??
            const <Object?, Object?>{},
      );
      final pid = (args['playerId'] as num?)?.toInt();
      final target = pid == null ? null : _live[pid];
      if (target == null) {
        // 已 dispose 的迟到事件（原生释放有异步窗口），直接丢弃防串扰。
        return;
      }
      switch (args['type'] as String?) {
        case 'firstFrame':
          target.onFirstFrame?.call();
        case 'videoSize':
          final width = (args['width'] as num?)?.toInt() ?? 0;
          final height = (args['height'] as num?)?.toInt() ?? 0;
          target.onVideoSize?.call(width, height);
        case 'error':
          final code = (args['errorCode'] as num?)?.toInt() ?? 0;
          final message = (args['message'] as String?) ?? '';
          target.onError?.call(code, message);
      }
    });
  }

  /// 探测设备是否带指定 mime 的解码器（仅供 CI 集成测试预检，
  /// 生产 UI 不调用）。失败/不支持一律返回 false。
  static Future<bool> hasDecoder(String mime) async {
    try {
      final r = await _channel.invokeMethod<bool>(
        'hasDecoder',
        <String, Object?>{'mime': mime},
      );
      return r == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 创建并起播。失败（含 MissingPluginException）原样抛出，由调用方归一到退避。
  static Future<HaosCameraMedia3Player> create({
    required String url,
    required Map<String, String> headers,
    required bool muted,
  }) async {
    _ensureHandler();
    final res = await _channel.invokeMethod<Object?>(
      'create',
      <String, Object?>{'url': url, 'headers': headers, 'muted': muted},
    );
    final map = Map<Object?, Object?>.from(res as Map<Object?, Object?>);
    final player = HaosCameraMedia3Player._(
      (map['playerId'] as num).toInt(),
      (map['textureId'] as num).toInt(),
    );
    _live[player.playerId] = player;
    return player;
  }

  /// 复用同一 Player 换流（令牌刷新/重试），对齐 HA 官方跨次播放复用。
  Future<void> setUrl({
    required String url,
    required Map<String, String> headers,
    required bool muted,
  }) async {
    await _channel.invokeMethod<void>('setUrl', <String, Object?>{
      'playerId': playerId,
      'url': url,
      'headers': headers,
      'muted': muted,
    });
  }

  Future<void> setMuted(bool muted) async {
    await _channel.invokeMethod<void>('setMuted', <String, Object?>{
      'playerId': playerId,
      'muted': muted,
    });
  }

  Future<void> dispose() async {
    if (_live.remove(playerId) == null) return; // 幂等：重复 dispose 直接返回
    try {
      await _channel.invokeMethod<void>('dispose', <String, Object?>{
        'playerId': playerId,
      });
    } on MissingPluginException {
      // FlutterEngine 已卸载：原生 cleanUpFlutterEngine 已统一释放。
    } on PlatformException {
      // 释放失败不阻塞卡片清理（原生 release 幂等）。
    }
  }
}
