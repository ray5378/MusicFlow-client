// CI 模拟器门禁（.github/workflows/camera-emulator-gate.yml）的真验证：
// 在 Android 模拟器内用真 media3 引擎（HaosCameraEngine）播 FFmpeg 模拟
// 摄像头 HLS 流（testsrc 彩条 → fMP4 滚动直播 m3u8，宿主机 python http.server
// 经 10.0.2.2 映射），断言真实出画——firstFrame 事件 + videoSize 宽高 > 0。
//
// 判据与真机「黑屏」等价：黑屏 = 流正常但渲染不出首帧；本测试超时未收到
// firstFrame 即失败，且 onError 会带 media3 原始 errorCode/message 用于归因。
//
// 编码覆盖（用户拍板：HEVC 是必须做好的功能，同为硬门禁）：
// * h264 →门口摄像头编码；hevc → 客厅/主卧摄像头编码。
// * 先经通道 hasDecoder 预检模拟器镜像解码器存在性：缺解码器时失败信息
//   明确指向「镜像/环境问题」而非播放链路，避免误归因。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:musicflow_client/features/haos/logic/camera_media3.dart';

/// 宿主机 http.server 端口（camera-emulator-gate.yml 里 ffmpeg + http.server）。
/// 模拟器访问宿主机 loopback 固定走 10.0.2.2。
const String _host = 'http://10.0.2.2:18090';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('模拟器预检：H.264/HEVC 解码器存在（镜像环境自检）', (tester) async {
    // 模拟器镜像（google_apis x86_64）自带 Google 软解 avc/hevc（API 24+）。
    // 若此处失败，说明镜像缺解码器，属 CI 环境问题，不是播放链路问题。
    expect(
      await HaosCameraMedia3Player.hasDecoder('video/avc'),
      isTrue,
      reason: '模拟器镜像缺 H.264 (video/avc) 解码器，需换 api-level/镜像',
    );
    expect(
      await HaosCameraMedia3Player.hasDecoder('video/hevc'),
      isTrue,
      reason: '模拟器镜像缺 HEVC (video/hevc) 解码器，需换 api-level/镜像',
    );
  });

  Future<void> playAndAssert(String codecDir, String mime) async {
    final url = '$_host/$codecDir/live.m3u8';
    final firstFrame = Completer<void>();
    final videoSize = Completer<String>();
    final errors = <String>[];

    final player = await HaosCameraMedia3Player.create(
      url: url,
      headers: const <String, String>{},
      muted: true,
    );
    player
      ..onFirstFrame = () {
        if (!firstFrame.isCompleted) firstFrame.complete();
      }
      ..onVideoSize = (int w, int h) {
        if (!videoSize.isCompleted && w > 0 && h > 0) {
          videoSize.complete('$w x $h');
        }
      }
      ..onError = (int code, String msg) {
        errors.add('$code:$msg');
        // 错误到达后尽快失败，缩短 CI 反馈周期。
        if (!firstFrame.isCompleted) {
          firstFrame.completeError(
            StateError('media3 报错 errorCode=$code message=$msg (mime=$mime)'),
          );
        }
      };

    try {
      // firstFrame：与真机黑屏等价的判据（渲染首帧完成）。
      await firstFrame.future.timeout(
        const Duration(seconds: 60),
        onTimeout: () => throw StateError(
          '60s 未收到 firstFrame（等价于真机黑屏）url=$url errors=$errors',
        ),
      );
      // videoSize：ExoPlayer 真实解码出流元数据（testsrc 源是 640x360）。
      final size = await videoSize.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => throw StateError(
          'firstFrame 后 10s 未收到 videoSize url=$url errors=$errors',
        ),
      );
      expect(int.parse(size.split(' ')[0]), greaterThan(0));
    } finally {
      await player.dispose(); // 幂等，dispose 后迟到事件由封装丢弃
    }
  }

  testWidgets('H.264 模拟摄像头流真实出画（门口编码）', (tester) async {
    await playAndAssert('h264', 'video/avc');
  });

  testWidgets('HEVC 模拟摄像头流真实出画（客厅/主卧编码）', (tester) async {
    await playAndAssert('hevc', 'video/hevc');
  });
}
