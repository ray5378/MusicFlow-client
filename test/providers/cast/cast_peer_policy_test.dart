// ADR-2「阶段 2a：cast 域纯策略外提」的**纯策略**单测。
//
// 覆盖范围（零成本可测，不需要宿主 controller / fake 平台）：
//   · lib/providers/cast/cast_peer_policy.dart
//       projectPolledPosition / adoptPolledPosition / isStaleSample /
//       applyVolumeShadow / applyTransportShadow / nextSmoothPosition /
//       resolveProgressTickMs / visiblePeers / selectAutoSelectCandidates
//
// 这些判定原先内联在 `cast_peer_provider.dart` 的 `CastPeerController`（StateNotifier）
// 里，属**库私有**成员、单测只能经整条控制器链路间接触达；阶段 2a 逐字搬运为顶层
// 纯函数后可直接做确定性覆盖（时间/平台等外部输入由入参注入）。宿主侧行为等价性
// 仍由既有 provider 回归（`test/providers/cast_peer_cov_test.dart` /
// `cast_peer_provider_test.dart`）兜底。
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/data/models/peer.dart';
import 'package:musicflow_client/providers/cast/cast_peer_policy.dart';

PeerStatus _status({
  String state = 'PLAYING',
  double position = 0,
  double duration = 0,
  int? volume,
  bool muted = false,
  bool active = false,
  int? reportedAtMs,
  int? updatedAtMs,
  double speed = 1,
}) =>
    PeerStatus(
      state: state,
      positionSeconds: position,
      durationSeconds: duration,
      volume: volume,
      muted: muted,
      active: active,
      reportedAtMs: reportedAtMs,
      updatedAtMs: updatedAtMs,
      speed: speed,
    );

PeerInfo _peer({
  required String id,
  required String name,
  String kind = 'dlna',
  bool available = true,
  bool self = false,
  bool queueActive = false,
}) =>
    PeerInfo(
      peerId: id,
      name: name,
      kind: kind,
      available: available,
      self: self,
      queueActive: queueActive,
    );

void main() {
  group('projectPolledPosition：客户端实例采样外推', () {
    test('非播放态 → 原样返回（暂停不漂移）', () {
      expect(
        projectPolledPosition(
          status: _status(
            state: 'PAUSED_PLAYBACK',
            position: 12,
            duration: 200,
            reportedAtMs: 1000,
          ),
          nowMs: 5000,
        ),
        12.0,
      );
    });

    test('reportedAt / updatedAt 都没有 → 原样返回（无从外推）', () {
      expect(
        projectPolledPosition(
          status: _status(position: 12, duration: 200),
          nowMs: 5000,
        ),
        12.0,
      );
    });

    // 2026-11-27:设备型 peer(AirPlay/DLNA/Sendspin)的 /status 是实时查询,
    // 没有 reportedAt,只有服务端在出口写入的 updatedAt(= 采样时刻)。
    // 客户端每 2s 轮询一次,不外推就会每拍把进度拽回快照值 —— 这是「暂停/跳回」的根因。
    test('设备型 peer:只有 updatedAt → 以 updatedAt 为锚点外推', () {
      expect(
        projectPolledPosition(
          status: _status(position: 10, duration: 200, updatedAtMs: 1000),
          nowMs: 5000,
        ),
        closeTo(14.0, 1e-9),
      );
    });

    test('设备型 peer:updatedAt 为 0 或负数 → 原样返回', () {
      for (final bad in [0, -1]) {
        expect(
          projectPolledPosition(
            status: _status(position: 12, duration: 200, updatedAtMs: bad),
            nowMs: 5000,
          ),
          12.0,
        );
      }
    });

    test('设备型 peer:updatedAt 过旧(>30s) → 原样返回', () {
      expect(
        projectPolledPosition(
          status: _status(position: 12, duration: 200, updatedAtMs: 1000),
          nowMs: 32000,
        ),
        12.0,
      );
    });

    test('设备型 peer:外推结果按 duration 夹紧', () {
      // age=10s（窗口内）→ 199+10=209 超过 duration 200 ⇒ 夹紧到 200。
      expect(
        projectPolledPosition(
          status: _status(position: 199, duration: 200, updatedAtMs: 1000),
          nowMs: 11000,
        ),
        200.0,
      );
    });

    test('reportedAt 与 updatedAt 同时存在 → reportedAt 优先(真实采样时刻更准)', () {
      // reportedAt=1000(age 4s) 优先于 updatedAt=3000(age 2s) ⇒ 14 而不是 12。
      expect(
        projectPolledPosition(
          status: _status(
            position: 10,
            duration: 200,
            reportedAtMs: 1000,
            updatedAtMs: 3000,
          ),
          nowMs: 5000,
        ),
        closeTo(14.0, 1e-9),
      );
    });

    test('reportedAt<=0 → 原样返回', () {
      expect(
        projectPolledPosition(
          status: _status(position: 12, duration: 200, reportedAtMs: 0),
          nowMs: 5000,
        ),
        12.0,
      );
    });

    test('age<=0（本端时钟落后）→ 原样返回', () {
      expect(
        projectPolledPosition(
          status: _status(position: 12, duration: 200, reportedAtMs: 9000),
          nowMs: 5000,
        ),
        12.0,
      );
    });

    test('age>30s（上报过旧）→ 原样返回', () {
      expect(
        projectPolledPosition(
          status: _status(position: 12, duration: 200, reportedAtMs: 1000),
          nowMs: 32000,
        ),
        12.0,
      );
    });

    test('age 恰为 30s → 仍外推（边界含上界）', () {
      expect(
        projectPolledPosition(
          status: _status(position: 10, duration: 200, reportedAtMs: 1000),
          nowMs: 31000,
        ),
        closeTo(40.0, 1e-9),
      );
    });

    test('正常外推：采样值 + age（连续推进）', () {
      expect(
        projectPolledPosition(
          status: _status(position: 10, duration: 200, reportedAtMs: 1000),
          nowMs: 5000,
        ),
        closeTo(14.0, 1e-9),
      );
    });

    test('有 duration → 夹紧到 [0, duration]', () {
      expect(
        projectPolledPosition(
          status: _status(position: 199, duration: 200, reportedAtMs: 1000),
          nowMs: 5000,
        ),
        200.0,
      );
    });

    test('duration<=0 → 不做夹紧（原样投影）', () {
      expect(
        projectPolledPosition(
          status: _status(position: 5, duration: 0, reportedAtMs: 1000),
          nowMs: 4000,
        ),
        closeTo(8.0, 1e-9),
      );
    });
  });

  group('adoptPolledPosition：轮询回写单向防抖', () {
    test('同曲内小回退（≤0.5s）→ 保留本地值，吞掉 0.1s 精度抖动', () {
      expect(adoptPolledPosition(projected: 10.0, local: 10.3), closeTo(10.3, 1e-9));
      expect(adoptPolledPosition(projected: 10.2, local: 10.5), closeTo(10.5, 1e-9));
      // 恰好 0.5s 也在容差内
      expect(adoptPolledPosition(projected: 10.0, local: 10.5), closeTo(10.5, 1e-9));
    });

    test('前进（projected ≥ local）→ 采纳服务端值，不影响真前进', () {
      expect(adoptPolledPosition(projected: 10.5, local: 10.0), closeTo(10.5, 1e-9));
      expect(adoptPolledPosition(projected: 10.0, local: 10.0), closeTo(10.0, 1e-9));
    });

    test('大回退（>0.5s）→ 采纳服务端值，真 seek 不被吞', () {
      expect(adoptPolledPosition(projected: 9.0, local: 10.0), closeTo(9.0, 1e-9));
      expect(adoptPolledPosition(projected: 0.0, local: 10.0), closeTo(0.0, 1e-9));
    });

    test('非同一首歌 → 一律采纳，换歌起点不被吞', () {
      expect(
        adoptPolledPosition(projected: 0.0, local: 0.3, sameSong: false),
        closeTo(0.0, 1e-9),
      );
      expect(
        adoptPolledPosition(projected: 2.0, local: 200.0, sameSong: false),
        closeTo(2.0, 1e-9),
      );
    });

    test('容差可调：0.5s 之外的小回退按自定义容差判定', () {
      expect(
        adoptPolledPosition(projected: 10.0, local: 10.4, toleranceSec: 0.3),
        closeTo(10.0, 1e-9),
      );
    });

    test('刚超出容差（0.6s）→ 采纳，防抖不是无界吞并', () {
      // 容差是硬上界:回退一旦超过 0.5s 就必须纠正,否则本地时钟会持续领先
      expect(adoptPolledPosition(projected: 10.0, local: 10.6), closeTo(10.0, 1e-9));
    });
  });

  group('isStaleSample：采样早于命令且在保护窗口内', () {
    test('无 reportedAt 且无 updatedAt → 恒 false（无基准可用）', () {
      expect(
        isStaleSample(
          status: _status(position: 1),
          commandAtMs: 5000,
          nowMs: 5500,
        ),
        isFalse,
      );
    });

    test('无 reportedAt 但有 updatedAt（设备型 peer）→ 用 updatedAt 当采样时刻', () {
      // 设备型 peer(DLNA/AirPlay/Sendspin/群组)不做周期上报,但有 updatedAt
      // = 服务端处理这次 /status 的时刻。不退到 updatedAt 的话影子窗口恒失效:
      // 点静音后 2s 内在途采样会把乐观态顶回旧值 -> 开关自己弹回、不回显。
      expect(
        isStaleSample(
          status: _status(position: 1, updatedAtMs: 4000),
          commandAtMs: 5000,
          nowMs: 5500,
        ),
        isTrue,
        reason: 'updatedAt 早于命令 -> 该采样不含本次命令结果',
      );
      expect(
        isStaleSample(
          status: _status(position: 1, updatedAtMs: 5600),
          commandAtMs: 5000,
          nowMs: 5700,
        ),
        isFalse,
        reason: 'updatedAt 追上命令 -> 正常采纳',
      );
    });

    test('reportedAt 优先于 updatedAt（local 实例的 updatedAt 是队列行写入时刻）', () {
      // local 的 updatedAt 实测与真实采样差几十秒,拿它当基准会误判陈旧;
      // 有 reportedAt 时必须只用 reportedAt。
      expect(
        isStaleSample(
          status: _status(position: 1, reportedAtMs: 6000, updatedAtMs: 1000),
          commandAtMs: 5000,
          nowMs: 6500,
        ),
        isFalse,
        reason: 'reportedAt 已追上命令,不受陈旧 updatedAt 影响',
      );
    });

    test('commandAtMs<=0 → false', () {
      expect(
        isStaleSample(
          status: _status(reportedAtMs: 1000),
          commandAtMs: 0,
          nowMs: 5500,
        ),
        isFalse,
      );
    });

    test('超出保护窗口 → false（超时后恢复采纳服务端值）', () {
      expect(
        isStaleSample(
          status: _status(reportedAtMs: 1000),
          commandAtMs: 5000,
          nowMs: 5000 + kCommandShadowWindowMs + 1,
        ),
        isFalse,
      );
    });

    test('窗口边界（now-command == window）→ 仍判定为陈旧', () {
      expect(
        isStaleSample(
          status: _status(reportedAtMs: 4000),
          commandAtMs: 5000,
          nowMs: 13000,
          windowMs: 8000,
        ),
        isTrue,
      );
    });

    test('采样早于命令 → true', () {
      expect(
        isStaleSample(
          status: _status(reportedAtMs: 4000),
          commandAtMs: 5000,
          nowMs: 6000,
        ),
        isTrue,
      );
    });

    test('采样追上命令（at>=command）→ false', () {
      expect(
        isStaleSample(
          status: _status(reportedAtMs: 5000),
          commandAtMs: 5000,
          nowMs: 6000,
        ),
        isFalse,
      );
      expect(
        isStaleSample(
          status: _status(reportedAtMs: 6000),
          commandAtMs: 5000,
          nowMs: 6000,
        ),
        isFalse,
      );
    });
  });

  group('applyVolumeShadow：音量类命令的滞后采样影子', () {
    test('陈旧采样 → 沿用本地 volume/muted，其余取上报值', () {
      final incoming = _status(
        state: 'PLAYING',
        position: 3,
        duration: 100,
        volume: 50,
        muted: true,
        active: true,
        reportedAtMs: 4000,
      );
      final current = _status(volume: 30, muted: false, active: true);
      final out = applyVolumeShadow(
        incoming: incoming,
        current: current,
        commandAtMs: 5000,
        nowMs: 6000,
      );
      expect(out.volume, 30);
      expect(out.muted, isFalse);
      expect(out.state, 'PLAYING');
      expect(out.positionSeconds, 3.0);
      expect(out.durationSeconds, 100.0);
      expect(out.active, isTrue);
      expect(out.reportedAtMs, 4000);
    });

    test('非陈旧（采样追上命令）→ 原样返回', () {
      final incoming = _status(volume: 50, muted: true, reportedAtMs: 6000);
      final current = _status(volume: 30, muted: false);
      final out = applyVolumeShadow(
        incoming: incoming,
        current: current,
        commandAtMs: 5000,
        nowMs: 6000,
      );
      expect(out.volume, 50);
      expect(out.muted, isTrue);
    });

    // 2026-11-27:影子重建曾经丢掉 updatedAtMs / speed,导致设备型 peer 在
    // 命令后 8s 窗口内外推基准被清空,进度又开始每拍回退。
    test('影子重建必须保留 updatedAtMs 与 speed（设备型外推基准不能丢）', () {
      final incoming = _status(
        position: 3,
        duration: 100,
        volume: 50,
        reportedAtMs: 4000,
        updatedAtMs: 4200,
        speed: 1.5,
      );
      final current = _status(volume: 30);
      final out = applyVolumeShadow(
        incoming: incoming,
        current: current,
        commandAtMs: 5000,
        nowMs: 6000,
      );
      expect(out.updatedAtMs, 4200);
      expect(out.speed, 1.5);
    });
  });

  group('applyTransportShadow：传输类命令的滞后采样影子', () {
    test('陈旧采样 → 沿用本地 state/active，其余取上报值', () {
      final incoming = _status(
        state: 'PLAYING',
        position: 3,
        duration: 100,
        volume: 50,
        muted: true,
        active: true,
        reportedAtMs: 4000,
      );
      final current = _status(state: 'PAUSED_PLAYBACK', active: false);
      final out = applyTransportShadow(
        incoming: incoming,
        current: current,
        commandAtMs: 5000,
        nowMs: 6000,
      );
      expect(out.state, 'PAUSED_PLAYBACK');
      expect(out.active, isFalse);
      expect(out.positionSeconds, 3.0);
      expect(out.volume, 50);
      expect(out.muted, isTrue);
      expect(out.reportedAtMs, 4000);
    });

    test('非陈旧 → 原样返回（含 PLAYING 覆盖 PAUSED）', () {
      final incoming =
          _status(state: 'PLAYING', active: true, reportedAtMs: 6000);
      final current = _status(state: 'PAUSED_PLAYBACK', active: false);
      final out = applyTransportShadow(
        incoming: incoming,
        current: current,
        commandAtMs: 5000,
        nowMs: 6000,
      );
      expect(out.state, 'PLAYING');
      expect(out.active, isTrue);
    });

    test('影子重建必须保留 updatedAtMs 与 speed（同 volume 影子）', () {
      final incoming = _status(
        state: 'PLAYING',
        active: true,
        reportedAtMs: 4000,
        updatedAtMs: 4200,
        speed: 0.75,
      );
      final current = _status(state: 'PAUSED_PLAYBACK', active: false);
      final out = applyTransportShadow(
        incoming: incoming,
        current: current,
        commandAtMs: 5000,
        nowMs: 6000,
      );
      expect(out.updatedAtMs, 4200);
      expect(out.speed, 0.75);
    });
  });

  group('nextSmoothPosition：平滑进度插值', () {
    test('非播放态 → 原样', () {
      expect(
        nextSmoothPosition(
          smoothPositionSeconds: 5,
          status: _status(state: 'PAUSED_PLAYBACK', duration: 200),
          tickMs: 500,
        ),
        5.0,
      );
    });

    test('duration<=0 → 原样', () {
      expect(
        nextSmoothPosition(
          smoothPositionSeconds: 5,
          status: _status(duration: 0),
          tickMs: 500,
        ),
        5.0,
      );
    });

    test('播放中按 tick 递增', () {
      expect(
        nextSmoothPosition(
          smoothPositionSeconds: 5,
          status: _status(duration: 200),
          tickMs: 500,
        ),
        closeTo(5.5, 1e-9),
      );
    });

    test('夹紧到 duration', () {
      expect(
        nextSmoothPosition(
          smoothPositionSeconds: 199.9,
          status: _status(duration: 200),
          tickMs: 500,
        ),
        200.0,
      );
    });
  });

  group('resolveProgressTickMs：插值间隔', () {
    test('Web → 250（不受平台影响）', () {
      expect(
        resolveProgressTickMs(isWeb: true, platform: TargetPlatform.android),
        250,
      );
    });

    test('桌面三平台 → 500', () {
      for (final p in <TargetPlatform>[
        TargetPlatform.windows,
        TargetPlatform.macOS,
        TargetPlatform.linux,
      ]) {
        expect(resolveProgressTickMs(isWeb: false, platform: p), 500);
      }
    });

    test('移动/其它 → 250', () {
      for (final p in <TargetPlatform>[
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.fuchsia,
      ]) {
        expect(resolveProgressTickMs(isWeb: false, platform: p), 250);
      }
    });
  });

  group('visiblePeers / selectAutoSelectCandidates：启动自动选中', () {
    test('visiblePeers：available 或 self 均可见', () {
      final peers = <PeerInfo>[
        _peer(id: 'a', name: 'A', available: true),
        _peer(id: 'b', name: 'B', available: false),
        _peer(id: 'c', name: 'C', available: false, self: true),
      ];
      expect(visiblePeers(peers).map((p) => p.peerId), <String>['a', 'c']);
    });

    test('selectAutoSelectCandidates：排除 self / 不可用 / 无活跃队列', () {
      final visible = <PeerInfo>[
        _peer(id: 'self', name: '本机', kind: 'local', self: true, queueActive: true),
        _peer(id: 'off', name: '离线', available: false, queueActive: true),
        _peer(id: 'idle', name: '空闲', queueActive: false),
        _peer(id: 'ok', name: '在播', queueActive: true),
      ];
      expect(
        selectAutoSelectCandidates(visible).map((p) => p.peerId),
        <String>['ok'],
      );
    });

    test('selectAutoSelectCandidates：按 类别序(本机>群组>其它) → 名称 排序', () {
      final visible = <PeerInfo>[
        _peer(id: 'dlna-z', name: 'Z DLNA', kind: 'dlna', queueActive: true),
        _peer(id: 'grp-b', name: 'B 群组', kind: 'group', queueActive: true),
        _peer(id: 'loc-a', name: 'A 本机', kind: 'local', queueActive: true),
        _peer(id: 'dlna-a', name: 'A DLNA', kind: 'dlna', queueActive: true),
        _peer(id: 'grp-a', name: 'A 群组', kind: 'group', queueActive: true),
      ];
      expect(
        selectAutoSelectCandidates(visible).map((p) => p.peerId),
        <String>['loc-a', 'grp-a', 'grp-b', 'dlna-a', 'dlna-z'],
      );
    });

    test('selectAutoSelectCandidates：空输入 → 空列表', () {
      expect(selectAutoSelectCandidates(<PeerInfo>[]), isEmpty);
    });
  });

  group('applyMutedEchoGuard：静音命令的回读确认窗口', () {
    test('未下发过静音命令 → 原样返回', () {
      final incoming = _status(muted: true, volume: 23);
      final out = applyMutedEchoGuard(
        incoming: incoming,
        current: _status(muted: false, volume: 23),
        muteCommandAtMs: 0,
        nowMs: 10000,
      );
      expect(identical(out, incoming), isTrue);
      expect(out.muted, isTrue);
    });

    test('窗口内回读与目标相反 → 沿用本地（否则开关自己弹回）', () {
      // 组静音按在线成员派生,要等设备 ACK 才在 /status 翻转;窗口内旧值必须挡住。
      final out = applyMutedEchoGuard(
        incoming: _status(muted: false, volume: 23),
        current: _status(muted: true, volume: 23),
        muteCommandAtMs: 10000,
        nowMs: 10200,
      );
      expect(out.muted, isTrue, reason: '本地目标优先');
      expect(out.volume, 23, reason: '只守 muted,音量取上报值');
      expect(out.updatedAtMs, isNull);
    });

    test('回读与目标一致 → 采纳并视为确认', () {
      final out = applyMutedEchoGuard(
        incoming: _status(muted: true, volume: 23),
        current: _status(muted: true, volume: 23),
        muteCommandAtMs: 10000,
        nowMs: 10200,
      );
      expect(out.muted, isTrue);
    });

    test('窗口过期 → 放行（命令失败时旧值落回来 = 失败外显）', () {
      final out = applyMutedEchoGuard(
        incoming: _status(muted: false, volume: 23),
        current: _status(muted: true, volume: 23),
        muteCommandAtMs: 10000,
        nowMs: 10000 + kMuteEchoWindowMs + 1,
      );
      expect(out.muted, isFalse, reason: '超时不再掩盖真实状态');
    });

    test('窗口边界（now - command == window）→ 仍守本地', () {
      final out = applyMutedEchoGuard(
        incoming: _status(muted: false),
        current: _status(muted: true),
        muteCommandAtMs: 10000,
        nowMs: 13000,
        windowMs: 3000,
      );
      expect(out.muted, isTrue);
    });

    test('重建状态时保留 reportedAt/updatedAt/speed（外推基准不能丢）', () {
      final out = applyMutedEchoGuard(
        incoming: _status(
          muted: false,
          volume: 40,
          reportedAtMs: 9000,
          updatedAtMs: 9500,
          speed: 1.5,
        ),
        current: _status(muted: true),
        muteCommandAtMs: 10000,
        nowMs: 10100,
      );
      expect(out.muted, isTrue);
      expect(out.reportedAtMs, 9000);
      expect(out.updatedAtMs, 9500);
      expect(out.speed, 1.5);
      expect(out.volume, 40);
    });
  });
}
