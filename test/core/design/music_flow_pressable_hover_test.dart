import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';

void main() {
  Widget app(Widget child) {
    return MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: Center(child: child)),
    );
  }

  BoxDecoration foregroundDecorationOf(
    WidgetTester tester,
    Finder pressable,
  ) {
    final container = tester.widget<AnimatedContainer>(
      find
          .descendant(of: pressable, matching: find.byType(AnimatedContainer))
          .first,
    );
    return container.foregroundDecoration! as BoxDecoration;
  }

  testWidgets('不透明子组件悬停时前景高亮仍可见，移出后消失', (tester) async {
    final colors = MusicFlowColors.light();
    await tester.pumpWidget(
      app(
        MusicFlowPressable(
          onPressed: () {},
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 120,
            height: 40,
            color: Colors.white,
            alignment: Alignment.center,
            child: const Text('按钮'),
          ),
        ),
      ),
    );

    final pressable = find.byType(MusicFlowPressable);
    expect(foregroundDecorationOf(tester, pressable).color, isNull);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);
    await gesture.moveTo(tester.getCenter(pressable));
    await tester.pump();

    expect(
      foregroundDecorationOf(tester, pressable).color,
      colors.accent.withValues(alpha: 0.08),
    );

    await gesture.moveTo(const Offset(5, 5));
    await tester.pump();
    expect(foregroundDecorationOf(tester, pressable).color, isNull);
  });

  testWidgets('实底主按钮悬停用前景色叠色而非同色 accent', (tester) async {
    final colors = MusicFlowColors.light();
    await tester.pumpWidget(
      app(
        MusicFlowButton(
          label: '保存并连接',
          onPressed: () {},
        ),
      ),
    );

    final pressable = find.byType(MusicFlowPressable);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);
    await gesture.moveTo(tester.getCenter(pressable));
    await tester.pump();

    expect(
      foregroundDecorationOf(tester, pressable).color,
      colors.onAccent.withValues(alpha: 0.08),
    );
  });

  testWidgets('关闭 hover 叠色（透明）时不绘制前景高亮', (tester) async {
    await tester.pumpWidget(
      app(
        MusicFlowPressable(
          onPressed: () {},
          hoverOverlayColor: Colors.transparent,
          child: const SizedBox(width: 120, height: 40),
        ),
      ),
    );

    final pressable = find.byType(MusicFlowPressable);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);
    await gesture.moveTo(tester.getCenter(pressable));
    await tester.pump();

    expect(foregroundDecorationOf(tester, pressable).color, isNull);
  });
}
