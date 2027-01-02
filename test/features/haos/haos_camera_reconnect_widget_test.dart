import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/features/haos/logic/haos_strings.dart';
import 'package:musicflow_client/features/haos/models/haos_models.dart';
import 'package:musicflow_client/features/haos/state/haos_controller.dart';
import 'package:musicflow_client/features/haos/widgets/haos_camera.dart';

class _FakeHaosController extends HaosController {
  int calls = 0;

  @override
  HaosState build() => HaosState(
        status: HaosStatus(configured: true, connected: true, state: 'connected'),
        dashboard: HaosDashboard(),
      );

  @override
  Future<HaosCameraStream?> buildCameraStream(String entityId) async {
    calls += 1;
    return null;
  }
}

final _strings = HaosStrings(<String, String>{
  'camera.reconnecting': '连接失败，正在自动重连…',
  'camera.unsupported': '该摄像头不支持实时流（或取流失败）',
  'camera.loading': '正在连接实时流…',
  'camera.connecting': '连接中',
  'camera.live': '实时',
  'camera.retry': '重试',
  'control.notConnected': '未连接',
});

Widget _wrap(_FakeHaosController ctl, {bool visible = true, bool preview = false}) {
  return ProviderScope(
    overrides: <Override>[haosControllerProvider.overrideWith(() => ctl)],
    child: MaterialApp(
      home: Scaffold(
        body: TickerMode(
          enabled: visible,
          child: SizedBox(
            width: 300,
            height: 300,
            child: CardCamera(
              card: HaosCard(id: 'c1', type: 'camera')
                ..entities = <String>['camera.test_stream'],
              strings: _strings,
              preview: preview,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('取流失败按指数退避自动重连，并显示重连中文案', (tester) async {
    final ctl = _FakeHaosController();
    await tester.pumpWidget(_wrap(ctl));
    await tester.pump();
    await tester.pump();
    expect(ctl.calls, 1);
    expect(find.text('连接失败，正在自动重连…'), findsOneWidget);

    // 首档 3s ±20%：2.3s 时尚未触发，累计 3.7s 后触发第 2 次。
    await tester.pump(const Duration(milliseconds: 2300));
    expect(ctl.calls, 1);
    await tester.pump(const Duration(milliseconds: 1400));
    expect(ctl.calls, 2);

    // 次档 6s ±20%：累计再推 7.1s 后触发第 3 次。
    await tester.pump(const Duration(milliseconds: 7100));
    expect(ctl.calls, 3);
  });

  testWidgets('TickerMode 静音期间零起播、零重连定时器', (tester) async {
    final ctl = _FakeHaosController();
    await tester.pumpWidget(_wrap(ctl, visible: false));
    await tester.pump();
    expect(ctl.calls, 0);
    await tester.pump(const Duration(seconds: 60));
    expect(ctl.calls, 0);
  });

  testWidgets('左上角状态角标：未出画=连接中+转圈，出画=绿色实心圆点+实时', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HaosCameraLiveBadge(live: false, strings: _strings),
        ),
      ),
    );
    expect(find.text('连接中'), findsOneWidget);
    expect(find.byKey(const Key('haos-camera-connecting-spinner')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byKey(const Key('haos-camera-live-dot')), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HaosCameraLiveBadge(live: true, strings: _strings),
        ),
      ),
    );
    expect(find.text('实时'), findsOneWidget);
    final dot = tester.widget<Container>(
      find.byKey(const Key('haos-camera-live-dot')),
    );
    final deco = dot.decoration! as BoxDecoration;
    expect(deco.color, HaosCameraLiveBadge.liveDotColor);
    expect(deco.shape, BoxShape.circle);
    expect(find.byKey(const Key('haos-camera-connecting-spinner')), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('预览态（不启动实时流）画面左上角显示连接中角标', (tester) async {
    final ctl = _FakeHaosController();
    await tester.pumpWidget(_wrap(ctl, preview: true));
    await tester.pump();
    await tester.pump();
    expect(ctl.calls, 0, reason: '预览态不启动实时流');
    expect(find.byKey(const Key('haos-camera-connecting-spinner')), findsOneWidget);
    expect(find.text('连接中'), findsOneWidget);
    expect(find.byKey(const Key('haos-camera-live-dot')), findsNothing);
  });
}
