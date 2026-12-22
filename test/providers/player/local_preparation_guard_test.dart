// 本机播放「服务端提前准备」链路回归守卫（2026-12-23）。
//
// 与 MusicFlow backend/tests/source/localPreparation.guard.test.ts 配套：
// 服务端已提供 local-status 曲末预热 / probe prepare / prefetch=1 语义，
// 客户端这两个文件一旦把请求字段或第一候选选择改回旧逻辑，线上就会退化成
// 「只有服务端预取窗口，没有实际下一首提前准备」。
// 本文件只做静态源码契约断言，不启动播放器，放进 blocking playback-chain-guard。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

String _methodBody(String src, String signature) {
  final start = src.indexOf(signature);
  expect(start, greaterThanOrEqualTo(0), reason: '找不到方法签名: $signature');
  final end = src.indexOf('\n  }', start);
  expect(end, greaterThan(start), reason: '找不到方法结束: $signature');
  return src.substring(start, end);
}

void main() {
  group('本机播放服务端提前准备链路守卫', () {
    late String helpers;
    late String session;
    setUpAll(() {
      helpers = _read('lib/providers/player/player_playback_helpers.dart');
      session = _read('lib/providers/cast/cast_peer_session.dart');
    });

    test('probe 必须带 peerId + prepare=true（服务端按本机桶提前预取）', () {
      final body = _methodBody(helpers, 'Future<void> _probeUpcoming() async {');
      expect(body, contains("'/rest/api/v1/stream/probe'"));
      expect(body, contains('castPeerControllerProvider.notifier).localPeerId'));
      expect(body, contains("'peerId': peerId"));
      expect(body, contains("'prepare': true"));
      expect(body, isNot(contains("data: {'songIds': cands}")));
    });

    test('第一候选始终保留实际下一首，已判 unplayable 跳过', () {
      final body = _methodBody(helpers, 'Future<void> _probeUpcoming() async {');
      expect(body, contains('bool pickCandidate(Song s, bool first)'));
      expect(body, contains('if (_isKnownUnplayable(s.id)) return false;'));
      expect(body, contains('if (!_probeNeedsRefresh(s.id) && !first) return false;'));
      expect(body, contains('pickCandidate(queue[order[pos + k]], used == 0)'));
      expect(body, contains('order.indexOf(currentIndex)'));
    });

    test('临近曲末补探仍会重跑 _probeUpcoming（probe 结论过期会重探）', () {
      final body = _methodBody(helpers, 'void _maybeProbeNearEnd() {');
      expect(body, contains('_probeUpcoming()'));
    });

    test('本机播放持续上报 /local-status（服务端曲末预热的唯一触发源）', () {
      expect(
        session,
        contains("'/rest/api/v1/peers/\${Uri.encodeComponent(pid)}/local-status'"),
      );
      expect(session, contains("'state': playState"));
      expect(session, contains("'position':"));
      expect(session, contains("'duration':"));
      expect(session, contains("'volume':"));
      expect(session, contains("'songId': songId"));
      expect(session, contains('Timer.periodic(const Duration(seconds: 4)'));
      expect(session, contains('_startLocalStatusReporting()'));
    });
  });
}
