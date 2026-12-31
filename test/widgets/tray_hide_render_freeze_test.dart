// 托盘/关闭窗口渲染冻结守卫（CI 专用，纯质量观察配套测试）。
//
// 背景：主窗口「关闭到托盘」走原生 SW_HIDE，AppLifecycleState 在该场景下
// 不可靠（可能停留 inactive/resumed）。项目用双通道门控：
//   * windowOccludedProvider —— 原生层 com.musicflow.app/window-visible
//     主动上报（WM_SIZE / WM_SHOWWINDOW / 托盘路径），SW_HIDE 必达；
//   * appVisibilityProvider —— AppLifecycleState 门控（最小化/后台）。
// 二者由 isRenderingActiveProvider 汇总，经 AppVisibilityScope 以全局
// TickerMode 静音全部子级动画。摄像头（haosCameraVisible + CardCamera
// didChangeDependencies 同步结算）等重渲染组件据此停拉流。
//
// 本守卫验证：任一通道置为不可见 → 渲染冻结；恢复 → 渲染恢复。
// 任何破坏这条真值链的回归都会在这里以测试失败暴露。
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/features/haos/widgets/haos_camera.dart';
import 'package:musicflow_client/providers/ui/app_visibility_provider.dart';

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

Future<void> _pumpHost(WidgetTester tester, GlobalKey<_TickerProbeState> key) async {
  await tester.pumpWidget(
    ProviderScope(
      child: AppVisibilityScope(
        child: MaterialApp(home: _TickerProbe(key: key)),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

int _ticksOf(GlobalKey<_TickerProbeState> probeKey) =>
    probeKey.currentState?.ticks ?? -1;

void main() {
  testWidgets('关闭到托盘：windowOccluded=false → 全局渲染冻结', (tester) async {
    final probeKey = GlobalKey<_TickerProbeState>();
    await _pumpHost(tester, probeKey);
    final before = _ticksOf(probeKey);
    expect(before, greaterThan(0));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(_TickerProbe)),
    );
    // 模拟原生层托盘隐藏通知（SW_HIDE → NotifyWindowVisible(false)）。
    container.read(windowOccludedProvider.notifier).state = false;
    // 用有限 pump 而非 pumpAndSettle：TickerMode 静音翻转的当帧仍可能
    // 存在一次残余调度帧，pumpAndSettle 对此会误判为「永不结束」。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      container.read(isRenderingActiveProvider),
      isFalse,
      reason: 'windowOccluded=false 必须冻结综合渲染门控',
    );
    expect(
      TickerMode.of(tester.element(find.byType(_TickerProbe))),
      isFalse,
      reason: '托盘隐藏必须全局静音 TickerMode',
    );
    final frozen = _ticksOf(probeKey);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_ticksOf(probeKey), frozen, reason: '托盘隐藏后渲染必须完全停止');

    // 模拟从托盘恢复（原生上报 true）。
    container.read(windowOccludedProvider.notifier).state = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(container.read(isRenderingActiveProvider), isTrue);
    final resumed = _ticksOf(probeKey);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_ticksOf(probeKey), greaterThan(resumed), reason: '托盘恢复后渲染恢复');
  });

  testWidgets('最小化/后台：lifecycle hidden → 渲染冻结；resumed → 恢复', (tester) async {
    final probeKey = GlobalKey<_TickerProbeState>();
    await _pumpHost(tester, probeKey);
    final before = _ticksOf(probeKey);
    expect(before, greaterThan(0));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(_TickerProbe)),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      container.read(appVisibilityProvider),
      isFalse,
      reason: 'lifecycle hidden 必须置为不可见（冻结渲染）',
    );
    final frozen = _ticksOf(probeKey);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_ticksOf(probeKey), frozen);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(container.read(appVisibilityProvider), isTrue);
    final resumed = _ticksOf(probeKey);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_ticksOf(probeKey), greaterThan(resumed));
  });

  testWidgets('haosCameraVisible：托盘隐藏（页面级门控关闭）必须停流', (tester) async {
    const screen = Size(1280, 720);
    const rect = Rect.fromLTWH(0, 0, 400, 300);
    expect(
      haosCameraVisible(
        routeCurrent: true,
        pageVisible: false, // 托盘隐藏 → 全局 TickerMode 静音
        rect: rect,
        screen: screen,
      ),
      isFalse,
      reason: '托盘隐藏时摄像头必须判定为不可见 → 停止拉流渲染',
    );
    // 滚出视口：几何不可见。
    expect(
      haosCameraVisible(
        routeCurrent: true,
        pageVisible: true,
        rect: const Rect.fromLTWH(0, -500, 400, 300),
        screen: screen,
      ),
      isFalse,
    );
    // 几何未就绪（首帧前）：退回页面级门控，不误停。
    expect(
      haosCameraVisible(
        routeCurrent: true,
        pageVisible: true,
        rect: null,
        screen: screen,
      ),
      isTrue,
    );
  });
}
