import 'dart:ui' show SemanticsAction;

import 'package:flutter/gestures.dart';

import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/features/player/widgets/player_scrubber.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('keeps a 48dp target and expands only while dragging thumb', (
    tester,
  ) async {
    double value = 25;
    var startCount = 0;
    var endCount = 0;
    var cancelCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: StatefulBuilder(
          builder: (context, setState) {
            return Scaffold(
              body: Center(
                child: SizedBox(
                  width: 240,
                  child: MusicFlowPlayerScrubber(
                    value: value,
                    min: 0,
                    max: 100,
                    secondaryValue: 60,
                    semanticLabel: '播放进度',
                    semanticValue: '${value.round()}%',
                    onChangeStart: (_) => startCount += 1,
                    onChangeEnd: (_) => endCount += 1,
                    onChangeCancel: (_) => cancelCount += 1,
                    onChanged: (next) => setState(() => value = next),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );

    final scrubber = find.byKey(
      const ValueKey<String>('musicflow-player-scrubber'),
    );
    expect(tester.getSize(scrubber).height, 48);
    expect(
      tester
          .getSize(
            find.byKey(
              const ValueKey<String>('musicflow-player-scrubber-thumb'),
            ),
          )
          .width,
      6,
    );

    // 圆点在 25% 处（宽 240 → x=60）。必须从圆点起拖，点轨道不生效。
    final gesture = await tester.startGesture(
      Offset(tester.getRect(scrubber).left + 60, tester.getCenter(scrubber).dy),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .getSize(
            find.byKey(
              const ValueKey<String>('musicflow-player-scrubber-thumb'),
            ),
          )
          .width,
      14,
    );

    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(value, greaterThan(50));
    expect((startCount, endCount, cancelCount), (1, 1, 0));
    expect(
      tester
          .getSize(
            find.byKey(
              const ValueKey<String>('musicflow-player-scrubber-thumb'),
            ),
          )
          .width,
      6,
    );
  });

  testWidgets(
    'tapping track does nothing; pressing thumb without moving issues no seek',
    (tester) async {
      double value = 20;
      var startCount = 0;
      var endCount = 0;
      var cancelCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: StatefulBuilder(
            builder: (context, setState) {
              return Center(
                child: SizedBox(
                  width: 240,
                  child: MusicFlowPlayerScrubber(
                    value: value,
                    min: 0,
                    max: 100,
                    semanticLabel: '播放进度',
                    onChangeStart: (_) => startCount += 1,
                    onChangeEnd: (_) => endCount += 1,
                    onChangeCancel: (_) => cancelCount += 1,
                    onChanged: (next) => setState(() => value = next),
                  ),
                ),
              );
            },
          ),
        ),
      );

      final scrubber = find.byKey(
        const ValueKey<String>('musicflow-player-scrubber'),
      );

      // 点轨道中间（50%）离圆点（20%）很远：不生效、不改值、不下发 seek。
      await tester.tapAt(tester.getCenter(scrubber));
      await tester.pump();
      expect((startCount, endCount, cancelCount), (0, 0, 0));
      expect(value, 20);

      // 按住圆点但没移动：算一次交互，但不下发 seek（对齐 HA pointerup 语义）。
      final thumbX = tester.getRect(scrubber).left + 48;
      await tester.tapAt(Offset(thumbX, tester.getCenter(scrubber).dy));
      await tester.pump();
      expect((startCount, endCount, cancelCount), (1, 0, 0));
      expect(value, 20);
    },
  );

  testWidgets('canceled gesture on thumb closes exactly one seek session', (
    tester,
  ) async {
    double value = 20;
    var startCount = 0;
    var endCount = 0;
    var cancelCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: StatefulBuilder(
          builder: (context, setState) {
            return Center(
              child: SizedBox(
                width: 240,
                child: MusicFlowPlayerScrubber(
                  value: value,
                  min: 0,
                  max: 100,
                  semanticLabel: '播放进度',
                  onChangeStart: (_) => startCount += 1,
                  onChangeEnd: (_) => endCount += 1,
                  onChangeCancel: (_) => cancelCount += 1,
                  onChanged: (next) => setState(() => value = next),
                ),
              ),
            );
          },
        ),
      ),
    );

    final scrubber = find.byKey(
      const ValueKey<String>('musicflow-player-scrubber'),
    );
    final gesture = await tester.startGesture(
      Offset(tester.getRect(scrubber).left + 48, tester.getCenter(scrubber).dy),
    );
    await tester.pumpAndSettle();
    await gesture.cancel();
    await tester.pump();

    expect((startCount, endCount, cancelCount), (1, 0, 1));
  });

  testWidgets('mouse press-and-hold on thumb without movement issues no seek', (
    tester,
  ) async {
    // 回归：按住 >= kPressTimeout(100ms) 时 drag 识别器在竞技场中败给 tap，
    // Flutter 会回调 onHorizontalDragCancel。旧实现无条件接 _cancel，点击 seek 会失效；
    // 新语义下这里「按住圆点没移动」本就不该 seek，但也不能误Cancel 掉会话状态。
    double value = 20;
    var startCount = 0;
    var endCount = 0;
    var cancelCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: StatefulBuilder(
          builder: (context, setState) {
            return Center(
              child: SizedBox(
                width: 400,
                child: MusicFlowPlayerScrubber(
                  value: value,
                  min: 0,
                  max: 100,
                  semanticLabel: '播放进度',
                  onChangeStart: (_) => startCount += 1,
                  onChangeEnd: (_) => endCount += 1,
                  onChangeCancel: (_) => cancelCount += 1,
                  onChanged: (next) => setState(() => value = next),
                ),
              ),
            );
          },
        ),
      ),
    );

    final scrubber = find.byKey(
      const ValueKey<String>('musicflow-player-scrubber'),
    );
    // 圆点在 20%（宽 400 → x=80）。鼠标按住 700ms 不动再松开。
    final gesture = await tester.startGesture(
      Offset(tester.getRect(scrubber).left + 80, tester.getCenter(scrubber).dy),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await gesture.up();
    await tester.pump();

    expect((startCount, endCount, cancelCount), (1, 0, 0));
    expect(value, 20);
  });

  testWidgets('drag previews locally and only issues one seek on release', (
    tester,
  ) async {
    double value = 30;
    final changed = <double>[];
    final ends = <double>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: StatefulBuilder(
          builder: (context, setState) {
            return Center(
              child: SizedBox(
                width: 300,
                child: MusicFlowPlayerScrubber(
                  value: value,
                  min: 0,
                  max: 100,
                  semanticLabel: '播放进度',
                  onChangeStart: (_) {},
                  onChangeEnd: ends.add,
                  onChanged: (next) {
                    changed.add(next);
                    setState(() => value = next);
                  },
                ),
              ),
            );
          },
        ),
      ),
    );

    final scrubber = find.byKey(
      const ValueKey<String>('musicflow-player-scrubber'),
    );
    // 圆点在 30%（宽 300 → x=90）。
    final gesture = await tester.startGesture(
      Offset(tester.getRect(scrubber).left + 90, tester.getCenter(scrubber).dy),
    );
    await tester.pumpAndSettle();
    expect(ends, isEmpty);

    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    expect(changed, isNotEmpty);
    expect(ends, isEmpty, reason: '拖动中只做本地预览，不下发 seek');

    await gesture.up();
    await tester.pump();
    expect(ends.length, 1, reason: '松手才下发一次 seek');
    expect(ends.single, greaterThan(40));
  });

  testWidgets('exposes adjustable slider semantics', (tester) async {
    double value = 50;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: StatefulBuilder(
          builder: (context, setState) {
            return MusicFlowPlayerScrubber(
              value: value,
              min: 0,
              max: 100,
              semanticLabel: '播放进度',
              semanticValue: '${value.round()}%',
              semanticStep: 10,
              semanticValueFormatter: (next) => '${next.round()}%',
              onChanged: (next) => setState(() => value = next),
            );
          },
        ),
      ),
    );

    final finder = find.bySemanticsLabel('播放进度');
    final semantics = tester.getSemantics(finder).getSemanticsData();
    expect(semantics.hasAction(SemanticsAction.increase), isTrue);
    expect(semantics.hasAction(SemanticsAction.decrease), isTrue);
    expect(semantics.increasedValue, '60%');
    expect(semantics.decreasedValue, '40%');
    tester.semantics.increase(find.semantics.byLabel('播放进度'));
    await tester.pump();
    expect(value, 60);
    expect(tester.getSemantics(finder).getSemanticsData().value, '60%');
  });
}
