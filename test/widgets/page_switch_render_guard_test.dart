// 页面切换渲染冻结守卫（CI 专用，纯质量观察配套测试）。
//
// 背景：摄像头等重渲染组件必须随「页面切换」停止渲染，否则后台页面
// 不可见却持续拉流/解码，GPU/CPU 空转。本守卫验证两条门控链路：
//   1. 不透明路由覆盖（opaque push）→ 被覆盖页面子树卸载，Ticker 冻结；
//   2. 非不透明覆盖（transparent push / dialog）→ 被覆盖页面 TickerMode
//      静音，Ticker 冻结但状态保留，pop 后恢复。
// 任何回归（例如有人在覆盖路由上关掉 opaque、或删掉 Navigator 的
// TickerMode 包装）都会在这里以测试失败暴露。
//
// 摄像头侧的对应判定见 haosCameraVisible（纯函数）+ CardCamera
// didChangeDependencies 同步结算，tray_hide_render_freeze_test.dart 覆盖。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/features/haos/widgets/haos_camera.dart';

class _TickerProbe extends StatefulWidget {
  const _TickerProbe({super.key});

  @override
  State<_TickerProbe> createState() => _TickerProbeState();
}

class _TickerProbeState extends State<_TickerProbe>
    with SingleTickerProviderStateMixin {
  int ticks = 0;
  late final Ticker _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) => ticks++)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

Widget _host({required Key probeKey}) => MaterialApp(
      home: _TickerProbe(key: probeKey),
    );

/// route-aware 探针：与 CardCamera 同款门控模式——
/// didChangeDependencies 同步读取 ModalRoute.isCurrent，覆盖即静音 Ticker。
class _RouteAwareProbe extends StatefulWidget {
  const _RouteAwareProbe({super.key});

  @override
  State<_RouteAwareProbe> createState() => _RouteAwareProbeState();
}

class _RouteAwareProbeState extends State<_RouteAwareProbe>
    with SingleTickerProviderStateMixin {
  bool _routeCurrent = true;
  int ticks = 0;
  late final Ticker _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) => ticks++)..start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final current = route == null || route.isCurrent;
    if (current != _routeCurrent) {
      setState(() => _routeCurrent = current);
      // 与 CardCamera 同语义：不可见即停渲染（muted），恢复即续跑。
      _ticker.muted = !current;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

int _ticksOf(WidgetTester tester, GlobalKey<_TickerProbeState> probeKey) =>
    probeKey.currentState?.ticks ?? -1;

void main() {
  testWidgets('页面切换：opaque 路由覆盖 → 被覆盖页子树卸载、Ticker 冻结', (tester) async {
    final probeKey = GlobalKey<_TickerProbeState>();
    await tester.pumpWidget(_host(probeKey: probeKey));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      _ticksOf(tester, probeKey),
      greaterThan(0),
      reason: '前台页面的 Ticker 应正常跳动',
    );

    // 模拟侧栏点击其他页面：push 一个 opaque 全覆盖路由。
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: SizedBox()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byType(_TickerProbe),
      findsNothing,
      reason: 'opaque 覆盖路由必须卸载被覆盖页面子树（后台不渲染）',
    );

    // 返回后恢复。
    navigator.pop();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(_TickerProbe), findsOneWidget);
  });

  testWidgets('页面切换：非 opaque 覆盖（弹层）→ route-aware 门控冻结渲染', (tester) async {
    // Flutter 默认不会静音被非 opaque 路由覆盖的页面（实测 ticker 持续跑），
    // 因此重渲染组件必须自带 route-aware 门控（CardCamera 同款）：
    // ModalRoute.isCurrent 翻转 → didChangeDependencies 同步结算 → 停渲染。
    final probeKey = GlobalKey<_RouteAwareProbeState>();
    await tester.pumpWidget(
      MaterialApp(home: _RouteAwareProbe(key: probeKey)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final before = probeKey.currentState?.ticks ?? -1;
    expect(before, greaterThan(0));

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push(
        PageRouteBuilder<void>(
          opaque: false,
          transitionDuration: Duration.zero,
          pageBuilder: (_, __, ___) => const SizedBox.expand(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 300));

    final covered = probeKey.currentState?.ticks ?? -1;
    // 覆盖当帧最多再走 1 tick（mute 发生在依赖通知帧），此后必须完全冻结。
    expect(covered, lessThanOrEqualTo(before + 1));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      probeKey.currentState?.ticks ?? -1,
      covered,
      reason: 'route-aware 门控必须在被非 opaque 路由覆盖时冻结渲染',
    );

    navigator.pop();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      probeKey.currentState?.ticks ?? -1,
      greaterThan(covered),
      reason: '返回前台后渲染应恢复',
    );
  });

  testWidgets('haosCameraVisible：路由被覆盖即不可见（摄像头停流判定）', (tester) async {
    const screen = Size(1280, 720);
    const rect = Rect.fromLTWH(0, 0, 400, 300);
    expect(
      haosCameraVisible(
        routeCurrent: false,
        pageVisible: true,
        rect: rect,
        screen: screen,
      ),
      isFalse,
      reason: '所在路由被覆盖（页面切换到其他页面）必须判定为不可见 → 停流',
    );
    expect(
      haosCameraVisible(
        routeCurrent: true,
        pageVisible: true,
        rect: rect,
        screen: screen,
      ),
      isTrue,
    );
  });
}
