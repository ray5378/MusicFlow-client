// 窗口可见性门控回归测试（Windows 页面残影 / 全屏打不开）：
//
// 用户录屏现象：
//   1) 切换侧栏页面后旧页面残留（新页面路由转场停在 0.86 起始透明度）；
//   2) 打开全屏播放页只见背景、前景不可见（routeAnimation 停在 0）。
//
// 根因：最小化到任务栏后 windowOccludedProvider 停在 false（恢复路径漏发
// window-visible=true）→ TickerMode 全局静音 → 路由 AnimationController
// 永不推进。本测试锁定「冻结时转场停在 0.86」与「resumed 自愈后走完到 1」。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/providers/ui/app_visibility_provider.dart';

void main() {
  testWidgets('窗口遮挡冻结：路由转场卡在 0.86；生命周期 resumed 自愈后完成到 1', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: AppVisibilityScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MusicFlowPageRoute<void>(
                          context: context,
                          builder: (_) =>
                              const Scaffold(body: Center(child: Text('第二页'))),
                        ),
                      );
                    },
                    child: const Text('打开第二页'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 失焦但窗口仍可见（inactive）不影响；随后模拟最小化按钮上报 false。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    container.read(windowOccludedProvider.notifier).state = false;
    await tester.pump();

    await tester.tap(find.text('打开第二页'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.text('第二页'), findsOneWidget);
    final frozenFade = tester.widget<FadeTransition>(
      find
          .ancestor(of: find.text('第二页'), matching: find.byType(FadeTransition))
          .first,
    );
    // TickerMode 静音：动画值停在 0 → 起始透明度 0.86（旧页面透出残影）。
    expect(frozenFade.opacity.value, closeTo(0.86, 0.001));

    // 从任务栏还原：生命周期 resumed 证明窗口可见 → 自愈解除遮挡门控。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    // Ticker 解除静音后的首个帧只记录起始时间，再推进一帧才产生动画进度。
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(container.read(windowOccludedProvider), isTrue);
    expect(container.read(isRenderingActiveProvider), isTrue);
    final settledFade = tester.widget<FadeTransition>(
      find
          .ancestor(of: find.text('第二页'), matching: find.byType(FadeTransition))
          .first,
    );
    expect(settledFade.opacity.value, closeTo(1.0, 0.001));
  });
}
