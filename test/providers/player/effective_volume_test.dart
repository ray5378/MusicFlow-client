import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/providers/player/effective_volume.dart';

/// 有效音量纯函数单测:锁「直投 > peer > 本机」的显示优先级与
/// 「设备/peer 未回报音量回退本机」的兜底(避免显示成假的 0%)。
void main() {
  group('resolveEffectiveVolume', () {
    test('DLNA 直投且设备回报音量 → 设备音量(0-100 → 0-1)', () {
      expect(
        resolveEffectiveVolume(
          dlnaCasting: true,
          dlnaVolume: 40,
          peerActive: false,
          peerVolume: null,
          localVolume: 0.6,
        ),
        0.4,
      );
      expect(
        resolveEffectiveVolume(
          dlnaCasting: true,
          dlnaVolume: 100,
          peerActive: true,
          peerVolume: 20,
          localVolume: 0.6,
        ),
        1.0,
      );
    });

    test('DLNA 直投但设备未回报(0) → 回退本机音量(不是假 0%)', () {
      expect(
        resolveEffectiveVolume(
          dlnaCasting: true,
          dlnaVolume: 0,
          peerActive: false,
          peerVolume: null,
          localVolume: 0.6,
        ),
        0.6,
      );
    });

    test('peer 投屏且回报音量 → peer 音量(直投未激活时)', () {
      expect(
        resolveEffectiveVolume(
          dlnaCasting: false,
          dlnaVolume: 0,
          peerActive: true,
          peerVolume: 75,
          localVolume: 0.6,
        ),
        0.75,
      );
    });

    test('peer 投屏但未回报(null) → 回退本机音量', () {
      expect(
        resolveEffectiveVolume(
          dlnaCasting: false,
          dlnaVolume: 0,
          peerActive: true,
          peerVolume: null,
          localVolume: 0.6,
        ),
        0.6,
      );
    });

    test('本机(无投屏) → 本机音量', () {
      expect(
        resolveEffectiveVolume(
          dlnaCasting: false,
          dlnaVolume: 0,
          peerActive: false,
          peerVolume: null,
          localVolume: 0.35,
        ),
        0.35,
      );
    });

    test('peer 音量越界值收敛到 0..1', () {
      expect(
        resolveEffectiveVolume(
          dlnaCasting: false,
          dlnaVolume: 0,
          peerActive: true,
          peerVolume: 120,
          localVolume: 0.6,
        ),
        1.0,
      );
      expect(
        resolveEffectiveVolume(
          dlnaCasting: false,
          dlnaVolume: 0,
          peerActive: true,
          peerVolume: -5,
          localVolume: 0.6,
        ),
        0.0,
      );
    });
  });

  group('resolveEffectiveMuted', () {
    test('直投优先于投屏：只看设备回报的 muted', () {
      expect(
        resolveEffectiveMuted(
          dlnaCasting: true,
          dlnaMuted: true,
          peerActive: true,
          peerMuted: false,
        ),
        isTrue,
      );
      expect(
        resolveEffectiveMuted(
          dlnaCasting: true,
          dlnaMuted: false,
          peerActive: true,
          peerMuted: true,
        ),
        isFalse,
      );
    });

    test('投屏 peer（含群组）：取服务端派生 muted', () {
      expect(
        resolveEffectiveMuted(
          dlnaCasting: false,
          dlnaMuted: false,
          peerActive: true,
          peerMuted: true,
        ),
        isTrue,
      );
      expect(
        resolveEffectiveMuted(
          dlnaCasting: false,
          dlnaMuted: true,
          peerActive: true,
          peerMuted: false,
        ),
        isFalse,
        reason: '直投未激活时不采纳 dlna 的值',
      );
    });

    test('本机播放恒 false（静音观感由 UI 的 volume<=0 兜底）', () {
      expect(
        resolveEffectiveMuted(
          dlnaCasting: false,
          dlnaMuted: true,
          peerActive: false,
          peerMuted: true,
        ),
        isFalse,
      );
    });

    test('静音与音量正交：muted=true 时音量可以非 0', () {
      // 语义锁:静音不置 0 音量,两者互不推导 —— 所以 effectiveMuted 必须
      // 独立于 effectiveVolume,不能用「音量==0」反推。
      expect(
        resolveEffectiveMuted(
          dlnaCasting: true,
          dlnaMuted: true,
          peerActive: false,
          peerMuted: false,
        ),
        isTrue,
      );
      expect(
        resolveEffectiveVolume(
          dlnaCasting: true,
          dlnaVolume: 23,
          peerActive: false,
          peerVolume: null,
          localVolume: 0.8,
        ),
        closeTo(0.23, 1e-9),
      );
    });
  });
}
