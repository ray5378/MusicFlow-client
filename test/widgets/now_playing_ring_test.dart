import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/providers/ui/app_visibility_provider.dart';
import 'package:musicflow_client/widgets/now_playing_ring.dart';

Future<void> _pump(
  WidgetTester tester, {
  double size = 160,
  bool disableAnimations = false,
  bool visible = true,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appVisibilityProvider.overrideWith((ref) => visible)],
      child: MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: child!,
        ),
        home: Scaffold(
          body: Center(child: NowPlayingRing(size: size, borderRadius: 16)),
        ),
      ),
    ),
  );
  await tester.pump();
}

NowPlayingRingPainter _painter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(NowPlayingRing),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter! as NowPlayingRingPainter;
}

void main() {
  group('NowPlayingRing geometry', () {
    test('160 基准：线宽 2.5 / 外沿距封面 5（留缝 2.5 + 线宽 2.5）', () {
      expect(NowPlayingRing.strokeWidthFor(160), 2.5);
      expect(NowPlayingRing.outsetFor(160), 5.0);
      expect(NowPlayingRing.gap, 2.5);
    });

    test('线宽随封面等比缩放并钳制在 2–3.5px', () {
      expect(NowPlayingRing.strokeWidthFor(48), 2.0);
      expect(NowPlayingRing.strokeWidthFor(96), 2.0);
      expect(NowPlayingRing.strokeWidthFor(128), 2.0);
      expect(NowPlayingRing.strokeWidthFor(400), 3.5);
    });

    testWidgets('组件自身尺寸 = 封面 + 两侧光圈外扩与辉光留白', (tester) async {
      await _pump(tester, disableAnimations: true);
      final side = 160 + NowPlayingRing.framePaddingFor(160) * 2;
      expect(tester.getSize(find.byType(NowPlayingRing)), Size.square(side));
    });
  });

  group('NowPlayingRing 动效门控', () {
    testWidgets('默认：旋转 + 呼吸持续动画', (tester) async {
      await _pump(tester);

      expect(find.byType(NowPlayingRing), findsOneWidget);
      expect(_painter(tester).staticMode, isFalse);
      expect(tester.hasRunningAnimations, isTrue);
    });

    testWidgets('系统减少动效：停止动画，降级为静态描边环', (tester) async {
      await _pump(tester, disableAnimations: true);

      expect(find.byType(NowPlayingRing), findsOneWidget);
      expect(_painter(tester).staticMode, isTrue);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('窗口不可见：停止动画；恢复可见后重新旋转', (tester) async {
      await _pump(tester, visible: false);
      expect(_painter(tester).staticMode, isTrue);
      expect(tester.hasRunningAnimations, isFalse);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(NowPlayingRing)),
      );
      container.read(appVisibilityProvider.notifier).state = true;
      await tester.pump();
      expect(_painter(tester).staticMode, isFalse);
      expect(tester.hasRunningAnimations, isTrue);
    });

    testWidgets('运行期切换 appVisibility：动画随可见性停/启', (tester) async {
      await _pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(NowPlayingRing)),
      );
      expect(_painter(tester).staticMode, isFalse);

      container.read(appVisibilityProvider.notifier).state = false;
      await tester.pump();
      expect(_painter(tester).staticMode, isTrue);
      expect(tester.hasRunningAnimations, isFalse);

      container.read(appVisibilityProvider.notifier).state = true;
      await tester.pump();
      expect(_painter(tester).staticMode, isFalse);
      expect(tester.hasRunningAnimations, isTrue);
    });
  });
}
