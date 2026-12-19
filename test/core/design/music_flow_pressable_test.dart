import 'dart:ui' show PointerDeviceKind, SemanticsAction, Tristate;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget app(Widget child) {
    return MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: Center(child: child)),
    );
  }

  group('MusicFlowPressable semantics', () {
    testWidgets('simple media rows expose one label and a 48dp target', (
      tester,
    ) async {
      var activations = 0;

      await tester.pumpWidget(
        app(
          MusicFlowPressable(
            semanticLabel: '晨光，示例歌手，03:24',
            onPressed: () => activations++,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Semantics(
                  label: '晨光封面',
                  image: true,
                  child: const SizedBox.square(dimension: 32),
                ),
                const SizedBox(width: 8),
                const Text('晨光'),
              ],
            ),
          ),
        ),
      );

      expect(find.bySemanticsLabel('晨光，示例歌手，03:24'), findsOneWidget);
      expect(find.bySemanticsLabel('晨光封面'), findsNothing);
      expect(find.bySemanticsLabel('晨光'), findsNothing);
      expect(
        tester.getSize(find.byType(MusicFlowPressable)).height,
        greaterThanOrEqualTo(48),
      );

      await tester.tap(find.bySemanticsLabel('晨光，示例歌手，03:24'));
      expect(activations, 1);
    });

    testWidgets('composite rows preserve pause and delete child actions', (
      tester,
    ) async {
      var pauses = 0;
      var deletes = 0;

      await tester.pumpWidget(
        app(
          SizedBox(
            width: 320,
            child: MusicFlowPressable(
              semanticLabel: '晨光，正在下载，42%',
              semanticsMode: MusicFlowPressableSemanticsMode.explicitChildren,
              minimumSize: const Size(double.infinity, 72),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const ExcludeSemantics(child: Text('晨光，正在下载，42%')),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      MusicFlowIconButton(
                        icon: Icons.pause,
                        label: '暂停 晨光',
                        onPressed: () => pauses++,
                      ),
                      MusicFlowIconButton(
                        icon: Icons.delete_outline,
                        label: '删除 晨光',
                        onPressed: () => deletes++,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.bySemanticsLabel('晨光，正在下载，42%'), findsOneWidget);
      expect(find.bySemanticsLabel('暂停 晨光'), findsOneWidget);
      expect(find.bySemanticsLabel('删除 晨光'), findsOneWidget);
      final rowNode = tester.getSemantics(find.bySemanticsLabel('晨光，正在下载，42%'));
      expect(rowNode.flagsCollection.isButton, isFalse);
      expect(rowNode.flagsCollection.isEnabled, Tristate.none);
      expect(
        tester.getSize(find.bySemanticsLabel('暂停 晨光')),
        const Size(48, 48),
      );
      expect(
        tester.getSize(find.bySemanticsLabel('删除 晨光')),
        const Size(48, 48),
      );

      await tester.tap(find.bySemanticsLabel('暂停 晨光'));
      await tester.tap(find.bySemanticsLabel('删除 晨光'));
      expect(pauses, 1);
      expect(deletes, 1);
    });

    testWidgets('disabled targets expose state without an activation action', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          const MusicFlowPressable(
            semanticLabel: '不可播放歌曲',
            selected: true,
            child: Text('不可播放歌曲'),
          ),
        ),
      );

      final node = tester.getSemantics(find.bySemanticsLabel('不可播放歌曲'));
      expect(node.flagsCollection.isEnabled, Tristate.isFalse);
      expect(node.flagsCollection.isSelected, Tristate.isTrue);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
      expect(
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        0.5,
      );
    });

    testWidgets('toggle state is forwarded to the semantic node', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          MusicFlowPressable(
            semanticLabel: '离线模式',
            toggled: true,
            onPressed: () {},
            child: const Text('离线模式'),
          ),
        ),
      );

      final node = tester.getSemantics(find.bySemanticsLabel('离线模式'));
      expect(node.flagsCollection.isToggled, Tristate.isTrue);
      expect(node.flagsCollection.isEnabled, Tristate.isTrue);
    });
  });

  group('MusicFlowPressable focus feedback', () {
    for (final pointerKind in <PointerDeviceKind>[
      PointerDeviceKind.touch,
      PointerDeviceKind.mouse,
    ]) {
      testWidgets('$pointerKind activation does not request focus', (
        tester,
      ) async {
        final focusManager = FocusManager.instance;
        final previousStrategy = focusManager.highlightStrategy;
        focusManager.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        addTearDown(() => focusManager.highlightStrategy = previousStrategy);
        var activations = 0;

        await tester.pumpWidget(
          app(
            MusicFlowPressable(
              semanticLabel: '音乐流',
              selected: true,
              onPressed: () => activations++,
              child: const Text('音乐流'),
            ),
          ),
        );

        final pressable = find.byType(MusicFlowPressable);
        final focusNode = _pressableFocusNode(tester, pressable);
        expect(focusNode.hasPrimaryFocus, isFalse);

        await tester.tap(pressable, kind: pointerKind);
        await tester.pump();

        expect(activations, 1);
        expect(focusNode.hasPrimaryFocus, isFalse);
        expect(_focusBorderColor(tester, pressable), Colors.transparent);
        expect(
          tester
              .getSemantics(find.bySemanticsLabel('音乐流'))
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );
      });
    }

    testWidgets('Tab focus shows a ring and keeps keyboard activation', (
      tester,
    ) async {
      final focusManager = FocusManager.instance;
      final previousStrategy = focusManager.highlightStrategy;
      focusManager.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => focusManager.highlightStrategy = previousStrategy);
      var activations = 0;

      await tester.pumpWidget(
        app(
          MusicFlowPressable(
            semanticLabel: '播放',
            onPressed: () => activations++,
            child: const Text('播放'),
          ),
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();

      final pressable = find.byType(MusicFlowPressable);
      expect(_pressableFocusNode(tester, pressable).hasPrimaryFocus, isTrue);
      expect(
        _focusBorderColor(tester, pressable),
        tester.element(pressable).musicFlowColors.accent,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(activations, 2);
    });

    testWidgets('touch highlight mode hides the ring without clearing focus', (
      tester,
    ) async {
      final focusManager = FocusManager.instance;
      final previousStrategy = focusManager.highlightStrategy;
      focusManager.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => focusManager.highlightStrategy = previousStrategy);

      await tester.pumpWidget(
        app(
          MusicFlowPressable(
            semanticLabel: '队列',
            autofocus: true,
            onPressed: () {},
            child: const Text('队列'),
          ),
        ),
      );
      await tester.pump();

      final pressable = find.byType(MusicFlowPressable);
      final focusNode = _pressableFocusNode(tester, pressable);
      expect(focusNode.hasPrimaryFocus, isTrue);
      expect(
        _focusBorderColor(tester, pressable),
        tester.element(pressable).musicFlowColors.accent,
      );

      focusManager.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
      await tester.pump();

      expect(focusNode.hasPrimaryFocus, isTrue);
      expect(_focusBorderColor(tester, pressable), Colors.transparent);
    });

    testWidgets('a focused child control does not light the parent row', (
      tester,
    ) async {
      final focusManager = FocusManager.instance;
      final previousStrategy = focusManager.highlightStrategy;
      focusManager.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => focusManager.highlightStrategy = previousStrategy);

      await tester.pumpWidget(
        app(
          MusicFlowPressable(
            semanticLabel: '晨光，下载中',
            semanticsMode: MusicFlowPressableSemanticsMode.explicitChildren,
            onPressed: () {},
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const ExcludeSemantics(child: Text('晨光，下载中')),
                MusicFlowIconButton(
                  icon: Icons.pause,
                  label: '暂停晨光',
                  onPressed: () {},
                ),
              ],
            ),
          ),
        ),
      );

      final pressable = find.byWidgetPredicate(
        (widget) => widget is MusicFlowPressable && widget.semanticLabel == '晨光，下载中',
      );
      final focusNode = _pressableFocusNode(tester, pressable);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusNode.hasPrimaryFocus, isTrue);
      expect(
        _focusBorderColor(tester, pressable),
        tester.element(pressable).musicFlowColors.accent,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusNode.hasPrimaryFocus, isFalse);
      expect(focusNode.hasFocus, isTrue);
      expect(_focusBorderColor(tester, pressable), Colors.transparent);
      expect(FocusManager.instance.primaryFocus, isNot(focusNode));
    });
  });

  group('MusicFlowPressable press feedback', () {
    const highlightKey = ValueKey<String>('music-flow-press-highlight');

    testWidgets('按下不缩小，仍触发回调', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        app(
          MusicFlowPressable(
            onPressed: () => taps++,
            child: const SizedBox(
              key: ValueKey<String>('press-target'),
              width: 120,
              height: 80,
            ),
          ),
        ),
      );
      final target = find.byKey(const ValueKey<String>('press-target'));
      final rest = tester.getRect(target).size;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(MusicFlowPressable)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final pressed = tester.getRect(target).size;
      await gesture.up();
      await tester.pumpAndSettle();
      expect(taps, 1, reason: '松开后应触发 onPressed');
      expect(pressed, rest, reason: '按压缩放已全局移除，点击不缩小');
    });

    testWidgets('默认按下时绘制前景色高亮层', (tester) async {
      await tester.pumpWidget(
        app(
          MusicFlowPressable(
            onPressed: () {},
            child: const SizedBox(width: 120, height: 80),
          ),
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(MusicFlowPressable)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final highlight = find.byKey(highlightKey);
      expect(highlight, findsOneWidget);
      final container = tester.widget<Container>(highlight);
      final decoration = container.foregroundDecoration! as BoxDecoration;
      expect(decoration.color!.a, greaterThan(0));
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('pressedOverlayColor 透明时关闭内部次级高亮', (tester) async {
      await tester.pumpWidget(
        app(
          MusicFlowPressable(
            pressedOverlayColor: Colors.transparent,
            onPressed: () {},
            child: const SizedBox(width: 120, height: 80),
          ),
        ),
      );
      final highlight = find.byKey(highlightKey);
      expect(highlight, findsNothing);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(MusicFlowPressable)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(highlight, findsNothing, reason: '透明按下高亮不渲染前景色层');
      await gesture.up();
      await tester.pumpAndSettle();
    });
  });

  group('MusicFlowPressable secondary-button (right-click)', () {
    testWidgets('mouse right-click invokes onLongPress, not onPressed', (
      tester,
    ) async {
      var longPresses = 0;
      var presses = 0;

      await tester.pumpWidget(
        app(
          MusicFlowPressable(
            semanticLabel: '歌曲行',
            onPressed: () => presses++,
            onLongPress: () => longPresses++,
            child: const Text('歌曲行'),
          ),
        ),
      );

      final target = find.byType(MusicFlowPressable);
      expect(target, findsOneWidget);

      // 鼠标右键按下：直接触发长按回调（桌面端右键=菜单语义）。
      final gesture = await tester.startGesture(
        tester.getCenter(target),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(longPresses, 1);
      expect(presses, 0);
    });

    testWidgets('right-click without onLongPress does nothing', (
      tester,
    ) async {
      var presses = 0;

      await tester.pumpWidget(
        app(
          MusicFlowPressable(
            semanticLabel: '仅点击行',
            onPressed: () => presses++,
            child: const Text('仅点击行'),
          ),
        ),
      );

      final target = find.byType(MusicFlowPressable);
      final gesture = await tester.startGesture(
        tester.getCenter(target),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(presses, 0);
    });
  });
}

FocusNode _pressableFocusNode(WidgetTester tester, Finder pressable) {
  final container = find
      .descendant(of: pressable, matching: find.byType(AnimatedContainer))
      .first;
  return Focus.of(tester.element(container));
}

Color _focusBorderColor(WidgetTester tester, Finder pressable) {
  final container = tester.widget<AnimatedContainer>(
    find
        .descendant(of: pressable, matching: find.byType(AnimatedContainer))
        .first,
  );
  final decoration = container.foregroundDecoration! as BoxDecoration;
  return (decoration.border! as Border).top.color;
}
