
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:musicflow_client/providers/api/api_provider.dart';
import 'package:musicflow_client/providers/cast/peer_remote_control_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';

import '../../features/player/test_player_notifier.dart';
import '../../helpers/mocks.dart';

/// 音量回显：服务端 peer_volume_changed 推送命中当前遥控目标时立刻刷一次，
/// 不必等 2s /status 轮询；错目标 / 未注入 poller / 300ms 内重复推送一律跳过。
void main() {
  late MockSubsonicApiClient client;
  late _RecPlayer player;
  late ProviderContainer container;
  late PeerRemoteControlNotifier ctl;
  var pollCount = 0;

  setUp(() {
    pollCount = 0;
    client = MockSubsonicApiClient();
    when(() => client.getRaw(any(), receiveTimeout: any(named: 'receiveTimeout')))
        .thenAnswer((_) async => null);
    player = _RecPlayer(PlayerState());
    container = ProviderContainer(
      overrides: <Override>[
        subsonicApiClientProvider.overrideWithValue(client),
        playerProvider.overrideWith(() => player),
      ],
    );
    ctl = container.read(peerRemoteControlProvider.notifier);
  });

  tearDown(() => container.dispose());

  Map<String, dynamic> volMsg(String peerId, {num volume = 42, bool muted = false}) =>
      <String, dynamic>{
        'type': 'peer_volume_changed',
        'peer_id': peerId,
        'volume': volume,
        'muted': muted,
      };

  test('命中当前目标 → 触发一次即时刷新', () async {
    ctl
      ..noteActiveDeviceId('sendspin:abc')
      ..noteDeviceStatePoller(() async {
        pollCount++;
      });
    await ctl.handleServerMessage(volMsg('sendspin:abc', volume: 37, muted: true));
    expect(pollCount, 1);
  });

  test('group: 打码形式与裸 id 同口径命中', () async {
    ctl
      ..noteActiveDeviceId('group:living')
      ..noteDeviceStatePoller(() async {
        pollCount++;
      });
    await ctl.handleServerMessage(volMsg('group:living'));
    expect(pollCount, 1);
  });

  test('非当前目标 → 不刷新', () async {
    ctl
      ..noteActiveDeviceId('sendspin:abc')
      ..noteDeviceStatePoller(() async {
        pollCount++;
      });
    await ctl.handleServerMessage(volMsg('airplay:other'));
    expect(pollCount, 0);
  });

  test('未注入 poller / 空 peer_id → 不刷新也不抛错', () async {
    ctl.noteActiveDeviceId('sendspin:abc');
    await ctl.handleServerMessage(volMsg('sendspin:abc'));
    expect(pollCount, 0);
    ctl.noteDeviceStatePoller(() async {
      pollCount++;
    });
    await ctl.handleServerMessage(volMsg(''));
    expect(pollCount, 0);
  });

  test('300ms 内重复推送合并为一次', () async {
    ctl
      ..noteActiveDeviceId('sendspin:abc')
      ..noteDeviceStatePoller(() async {
        pollCount++;
      });
    await ctl.handleServerMessage(volMsg('sendspin:abc', volume: 10));
    await ctl.handleServerMessage(volMsg('sendspin:abc', volume: 20));
    await ctl.handleServerMessage(volMsg('sendspin:abc', volume: 30));
    expect(pollCount, 1);
  });
}

class _RecPlayer extends TestPlayerNotifier {
  _RecPlayer(super.state);
}
