// 回归守卫：MusicFlowHoverFloat 悬停/移出动画期间阴影必须随底色一起淡入淡出。
//
// 历史 bug：AnimatedContainer 在 decoration ↔ null 之间插值时，
// Flutter 的 BoxDecoration.scale / BoxShadow.scale 只缩偏移与模糊、
// 不缩阴影颜色，导致鼠标移出（或进入）高亮行时，阴影以全不透明度、
// 零模糊的实心黑块叠在底色下方，整行瞬间变暗成深灰。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/components/music_flow_hover_float.dart';

const Color _hoverFill = Color(0xFFE9EDF0);

Widget _host() {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: MusicFlowHoverFloat(
          borderRadius: BorderRadius.circular(8),
          hoverColor: _hoverFill,
          sheen: false,
          builder: (context, hovered) => SizedBox(
            width: 320,
            height: 64,
            child: Text(hovered ? 'hot' : 'rest'),
          ),
        ),
      ),
    ),
  );
}

BoxDecoration _decorationOf(WidgetTester tester) {
  final container = tester.widget<Container>(
    find
        .descendant(
          of: find.byType(AnimatedContainer),
          matching: find.byType(Container),
        )
        .first,
  );
  return container.decoration! as BoxDecoration;
}

void main() {
  testWidgets('移入/移出过程中阴影颜色随底色一起插值，不出现全黑实心块', (tester) async {
    await tester.pumpWidget(_host());

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();

    final center = tester.getCenter(find.byType(MusicFlowHoverFloat));

    // 移入：起点装饰必须已带同数量的全透明阴影，而不是 null。
    await gesture.moveTo(center);
    await tester.pump();
    final rest = _decorationOf(tester);
    expect(rest.color?.a ?? 0, 0);
    expect(rest.boxShadow, isNotNull);
    expect(rest.boxShadow, isNotEmpty);
    for (final shadow in rest.boxShadow!) {
      expect(shadow.color.a, 0);
    }

    // 移入中点：底色与阴影透明度都应在 0 与目标值之间。
    await tester.pump(const Duration(milliseconds: 40));
    final entering = _decorationOf(tester);
    final enterFillAlpha = entering.color!.a;
    final enterShadowAlphas = entering.boxShadow!
        .map((shadow) => shadow.color.a)
        .toList();
    expect(enterFillAlpha, greaterThan(0.05));
    expect(enterFillAlpha, lessThan(0.95));
    for (final alpha in enterShadowAlphas) {
      expect(alpha, greaterThan(0.0));
      expect(alpha, lessThan(0.35));
    }

    // 稳定悬停：阴影完全显现，底色为设定的亮色。
    await tester.pump(const Duration(milliseconds: 300));
    final hovered = _decorationOf(tester);
    expect(hovered.color, _hoverFill);
    final fullShadowAlphas = hovered.boxShadow!
        .map((shadow) => shadow.color.a)
        .toList();
    expect(fullShadowAlphas.every((alpha) => alpha > 0.3), isTrue);

    // 移出：中点阴影透明度必须同步衰减（旧实现此时阴影仍为全不透明度）。
    await gesture.moveTo(Offset.zero);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final leaving = _decorationOf(tester);
    final leaveShadowAlphas = leaving.boxShadow!
        .map((shadow) => shadow.color.a)
        .toList();
    for (var i = 0; i < leaveShadowAlphas.length; i++) {
      expect(leaveShadowAlphas[i], lessThan(fullShadowAlphas[i] * 0.75));
      expect(leaveShadowAlphas[i], greaterThan(0.0));
    }
    expect(leaving.color!.a, lessThan(0.95));
    expect(leaving.color!.a, greaterThan(0.0));

    // 移出完成：回到全透明底 + 全透明阴影。
    await tester.pump(const Duration(milliseconds: 300));
    final settled = _decorationOf(tester);
    expect(settled.color?.a ?? 0, 0);
    for (final shadow in settled.boxShadow!) {
      expect(shadow.color.a, 0);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('hoverEnabled=false：悬停不上浮/不投影/不换底色，builder 恒为未悬停', (
    tester,
  ) async {
    final hoveredStates = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: MusicFlowHoverFloat(
              borderRadius: BorderRadius.circular(8),
              hoverColor: _hoverFill,
              hoverEnabled: false,
              sheen: false,
              builder: (context, hovered) {
                hoveredStates.add(hovered);
                return const SizedBox(
                  width: 320,
                  height: 64,
                  child: Text('static'),
                );
              },
            ),
          ),
        ),
      ),
    );
    final containerFinder = find
        .descendant(
          of: find.byType(AnimatedContainer),
          matching: find.byType(Container),
        )
        .first;

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();
    expect(_decorationOf(tester).color?.a ?? 0, 0);

    await gesture.moveTo(tester.getCenter(find.byType(MusicFlowHoverFloat)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final decoration = _decorationOf(tester);
    expect(decoration.color?.a ?? 0, 0);
    for (final shadow in decoration.boxShadow!) {
      expect(shadow.color.a, 0);
    }
    final container = tester.widget<Container>(containerFinder);
    expect(container.transform?.getTranslation().y ?? 0, 0);
    expect(hoveredStates, isNotEmpty);
    expect(hoveredStates, everyElement(isFalse));
    expect(tester.takeException(), isNull);
  });

  testWidgets('悬停渐变底色（播放中行）回退时同样逐项插值', (tester) async {
    const gradient = LinearGradient(
      colors: <Color>[Color(0x2EF8BF28), Color(0x08F8BF28)],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: MusicFlowHoverFloat(
              borderRadius: BorderRadius.circular(8),
              baseGradient: gradient,
              sheen: false,
              builder: (context, hovered) =>
                  const SizedBox(width: 320, height: 64, child: Text('row')),
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();

    await gesture.moveTo(tester.getCenter(find.byType(MusicFlowHoverFloat)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    final entering = _decorationOf(tester);
    expect(entering.gradient, isA<LinearGradient>());
    expect(entering.color, isNull);
    // 渐变底保持黄色系（不插值出黑色），透明度随动画变化。
    final colors = (entering.gradient! as LinearGradient).colors;
    expect(colors.first.r, closeTo(0xF8 / 255, 0.01));
    expect(colors.first.g, closeTo(0xBF / 255, 0.01));
    expect(colors.first.a, greaterThan(0.0));
    expect(colors.first.a, lessThan(0.2));
    expect(tester.takeException(), isNull);
  });
}
