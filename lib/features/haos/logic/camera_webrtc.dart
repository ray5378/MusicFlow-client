// WebRTC 摄像头升级：HLS 先显、WebRTC 后台升级、失败静默仅试一次。
//
// 口径对齐 Web 端 CardCamera.vue startWebrtcUpgrade 与 HA 前端
// selectCameraStreams（src/data/camera-streams.ts）的「WebRTC is preferred
// whenever it plays, it has the lowest latency」优先策略；首帧等待上限对齐
// Web cameraReconnect.ts CAMERA_WEBRTC_FIRST_FRAME_TIMEOUT_MS = 12s。
//
// 信令经 MF REST 中继（POST webrtc/offer 一次性返回 answer+候选、
// POST webrtc/candidate trickle 中继，见 backend haClient.webrtcOffer），
// 媒体走客户端↔HA 直连。参考 HA 安卓 companion app：摄像头视频走 WebView
// 内浏览器 WebRTC（同一套 camera/webrtc/* 信令），原生侧仅麦克风对讲
// （HaSignalingClient.kt）；MF 复用同一信令协议由客户端 libwebrtc 直连。

import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';

/// 首帧等待上限：对齐 Web 端 CAMERA_WEBRTC_FIRST_FRAME_TIMEOUT_MS。
const int haosCameraWebRtcFirstFrameTimeoutMs = 12000;

/// 能力声明包含 web_rtc 才尝试升级（对齐 Web supportsWebRtcStream /
/// HA camera/capabilities 的 frontend_stream_types）。
bool haosCameraSupportsWebRtc(List<String>? streamTypes) {
  return streamTypes != null && streamTypes.contains('web_rtc');
}

enum CameraWebRtcOutcome {
  /// 已出帧，[CameraWebRtcUpgradeResult.renderer] 可直接渲染。
  upgraded,

  /// 能力声明不含 web_rtc（未产生任何连接）。
  noCapability,

  /// 协商/连接/首帧失败（所有资源已清理，静默留在 HLS）。
  failed,
}

class CameraWebRtcUpgradeResult {
  const CameraWebRtcUpgradeResult(
    this.outcome, {
    this.renderer,
    this.aspect = 0,
  });

  final CameraWebRtcOutcome outcome;

  /// 成功时返回已绑定远端流的渲染器（由调用方负责关闭整组资源）。
  final RTCVideoRenderer? renderer;

  /// 首帧宽高比（videoWidth/videoHeight），未知为 0。
  final double aspect;
}

/// 一次 WebRTC 后台升级会话。
///
/// 依赖以回调注入，信令走 HaosApi 的 MF 中继端点；本类不感知 Riverpod。
/// 生命周期：[start] 成功 upgraded 后，资源归调用方（[dispose] 统一清理，
/// 连接丢失经 [onLost] 通知）；失败路径已自动清理。
class CameraWebRtcUpgrade {
  CameraWebRtcUpgrade({
    required Future<List<String>?> Function() fetchStreamTypes,
    required Future<Map<String, dynamic>?> Function() fetchClientConfig,
    required Future<Map<String, dynamic>?> Function(String offerSdp) postOffer,
    required Future<void> Function(
      String sessionId,
      Map<String, dynamic> candidate,
    )
    postCandidate,
  }) : _fetchStreamTypes = fetchStreamTypes,
       _fetchClientConfig = fetchClientConfig,
       _postOffer = postOffer,
       _postCandidate = postCandidate;

  final Future<List<String>?> Function() _fetchStreamTypes;
  final Future<Map<String, dynamic>?> Function() _fetchClientConfig;
  final Future<Map<String, dynamic>?> Function(String offerSdp) _postOffer;
  final Future<void> Function(String sessionId, Map<String, dynamic> candidate)
  _postCandidate;

  /// 升级成功后连接断开/失败（调用方据此回退 HLS 重开整链）。
  void Function()? onLost;

  RTCVideoRenderer? _renderer;
  RTCPeerConnection? _pc;
  bool _disposed = false;
  bool _upgraded = false;

  Future<CameraWebRtcUpgradeResult> start() async {
    try {
      final types = await _fetchStreamTypes();
      if (_disposed) {
        return const CameraWebRtcUpgradeResult(
          CameraWebRtcOutcome.failed,
        );
      }
      if (!haosCameraSupportsWebRtc(types)) {
        return const CameraWebRtcUpgradeResult(
          CameraWebRtcOutcome.noCapability,
        );
      }
      Map<String, dynamic> configuration = <String, dynamic>{};
      try {
        final cc = await _fetchClientConfig();
        final conf = cc?['configuration'];
        if (conf is Map<String, dynamic>) {
          configuration = conf;
        }
      } catch (_) {
        // 无配置也继续：LAN 下主机候选足够（对齐 Web 端）。
      }
      final renderer = RTCVideoRenderer();
      await renderer.initialize();
      _renderer = renderer;
      final pc = await createPeerConnection(configuration);
      _pc = pc;
      // 升级成功后再断链：通知调用方退回 HLS 重开，保持有画面（对齐 Web）。
      pc.onConnectionState = (state) {
        if (_disposed || !_upgraded) return;
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state ==
                RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          onLost?.call();
        }
      };
      pc.onTrack = (event) {
        if (_disposed) return;
        if (event.track.kind == 'video' && event.streams.isNotEmpty) {
          renderer.srcObject = event.streams[0];
        }
      };
      pc.onIceCandidate = (candidate) {
        if (_disposed || _sessionId == null) return;
        // trickle 候选经 MF 中继转发给 HA；失败静默（ICE 还有本地候选兜底）。
        unawaited(
          _postCandidate(_sessionId!, <String, dynamic>{
            'candidate': candidate.candidate,
            'sdpMid': candidate.sdpMid,
            'sdpMLineIndex': candidate.sdpMLineIndex,
          }).catchError((Object _) {}),
        );
      };
      await pc.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );
      await pc.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );
      final offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
      // webrtc_interface 的 RTCSessionDescription.sdp 为可空：空/异常 SDP 直接判失败。
      final offerSdp = offer.sdp;
      if (offerSdp == null || !offerSdp.contains('v=0')) {
        await _cleanupAll();
        return const CameraWebRtcUpgradeResult(CameraWebRtcOutcome.failed);
      }
      final res = await _postOffer(offerSdp);
      if (_disposed) {
        return const CameraWebRtcUpgradeResult(
          CameraWebRtcOutcome.failed,
        );
      }
      final answer = res?['answer'];
      final sessionId = res?['session_id'];
      if (answer is! String || sessionId is! String || sessionId.isEmpty) {
        await _cleanupAll();
        return const CameraWebRtcUpgradeResult(CameraWebRtcOutcome.failed);
      }
      _sessionId = sessionId;
      await pc.setRemoteDescription(RTCSessionDescription(answer, 'answer'));
      final candidates = res?['candidates'];
      if (candidates is List) {
        for (final c in candidates) {
          if (_disposed || c is! Map) {
            continue;
          }
          try {
            await pc.addCandidate(
              RTCIceCandidate(
                c['candidate'] as String?,
                c['sdpMid'] as String?,
                (c['sdpMLineIndex'] as num?)?.toInt(),
              ),
            );
          } catch (_) {
            // 单条候选失败忽略（对齐 Web 端）。
          }
        }
      }
      // 首帧判定：videoWidth>0 即收到解码帧（HEVC 等 WebRTC 不支持的编码
      // 不会出帧 → 超时静默回退 HLS，与 Web 端 waitWebRtcFirstFrame 同构）。
      final got = await _waitFirstFrame(renderer);
      if (!got || _disposed) {
        await _cleanupAll();
        return const CameraWebRtcUpgradeResult(CameraWebRtcOutcome.failed);
      }
      _upgraded = true;
      return CameraWebRtcUpgradeResult(
        CameraWebRtcOutcome.upgraded,
        renderer: renderer,
        aspect: renderer.videoHeight > 0 && renderer.videoWidth > 0
            ? renderer.videoWidth / renderer.videoHeight
            : 0,
      );
    } catch (_) {
      await _cleanupAll();
      return const CameraWebRtcUpgradeResult(CameraWebRtcOutcome.failed);
    }
  }

  String? _sessionId;

  Future<bool> _waitFirstFrame(RTCVideoRenderer renderer) async {
    final deadline = DateTime.now().add(
      const Duration(milliseconds: haosCameraWebRtcFirstFrameTimeoutMs),
    );
    while (!_disposed) {
      if (renderer.videoWidth > 0 && renderer.videoHeight > 0) return true;
      if (DateTime.now().isAfter(deadline)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    return false;
  }

  /// 升级成功后由调用方在卡片销毁/退回 HLS 时调用；失败路径已自动清理。
  Future<void> dispose() => _cleanupAll();

  Future<void> _cleanupAll() async {
    if (_disposed) return;
    _disposed = true;
    final pc = _pc;
    _pc = null;
    final renderer = _renderer;
    _renderer = null;
    try {
      await pc?.close();
    } catch (_) {}
    try {
      await pc?.dispose();
    } catch (_) {}
    try {
      await renderer?.dispose();
    } catch (_) {}
  }
}
