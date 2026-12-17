// 回归守卫：歌曲行右侧「更多」按钮的两级悬停表现。
//
// 1. 整行悬停的高亮底色与底部阴影覆盖到「更多」按钮（整块高亮，不把按钮甩在外部）；
// 2. 整行高亮统一由 HoverFloat 铺满（强调色 8% 叠 raised），主内容区不再额外叠
//    InkWell 强调色，避免出现「左边有色、按钮区无色」的两截颜色；
// 3. 鼠标移到「更多」按钮上时，按钮再叠一层同色系更深一档的圆角底板（强调色 16%，
//    对齐 Web `.row-btn:hover`），不是白色/无色的表层块；鼠标离开按钮后二次高亮
//    平滑淡出，整行高亮仍保留；
// 4. 二次高亮底板常态为同色透明，进入/退出中段透明度平滑插值，不闪黑块。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';

const Key _moreKey = Key('music-flow-song-more-highlight');

Widget _harness({required VoidCallback onMore, bool dark = false}) {
  final song = Song(
    id: 's-more',
    title: 'Resident Evil Main Title Theme',
    artist: 'Marilyn Manson',
    album: 'Resident Evil (Music from and Inspired by the Motion Picture)',
    duration: 129,
    bitRate: 772,
    suffix: 'flac',
  );
  return ProviderScope(
    child: MaterialApp(
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      locale: const Locale('zh', 'CN'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: ListView(
          children: <Widget>[
            MusicFlowSongRow(
              song: song,
              index: 5,
              onPressed: () {},
              onMorePressed: onMore,
            ),
          ],
        ),
      ),
    ),
  );
}

MusicFlowColors _colors(WidgetTester tester) =>
    tester.element(find.byType(MusicFlowSongRow)).musicFlowColors;

Color _expectedRowFill(MusicFlowColors colors) =>
    Color.alphaBlend(colors.accent.withValues(alpha: 0.08), colors.raised);

Color _expectedMoreFill(MusicFlowColors colors) =>
    Color.alphaBlend(colors.accent.withValues(alpha: 0.16), colors.raised);

BoxDecoration _rowDecoration(WidgetTester tester) {
  final container = tester.widget<Container>(
    find
        .descendant(
          of: find.byType(MusicFlowHoverFloat),
          matching: find.byType(Container),
        )
        .first,
  );
  return container.decoration! as BoxDecoration;
}

BoxDecoration _moreDecoration(WidgetTester tester) {
  final container = tester.widget<Container>(
    find
        .descendant(of: find.byKey(_moreKey), matching: find.byType(Container))
        .first,
  );
  return container.decoration! as BoxDecoration;
}

Future<TestGesture> _attachMouse(WidgetTester tester) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: Offset.zero);
  await tester.pump();
  return gesture;
}

void main() {
  testWidgets('行悬停高亮整行同色并覆盖更多按钮，悬停按钮本身再叠同色系二次高亮', (tester) async {
    tester.view.physicalSize = const Size(1000, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var morePressed = 0;
    await tester.pumpWidget(_harness(onMore: () => morePressed++));
    final gesture = await _attachMouse(tester);
    addTearDown(gesture.removePointer);
    final colors = _colors(tester);

    // 移到行中部（非按钮区域）触发整行悬停。
    await gesture.moveTo(tester.getCenter(find.byType(MusicFlowSongRow)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final rowRect = tester.getRect(find.byType(MusicFlowSongRow));
    final moreRect = tester.getRect(find.byKey(_moreKey));
    final floatRect = tester.getRect(
      find
          .descendant(
            of: find.byType(MusicFlowHoverFloat),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
    // 整行高亮装饰盒（含阴影）左右包住更多按钮，不再把按钮留在高亮外。
    expect(floatRect.left, lessThanOrEqualTo(moreRect.left));
    expect(floatRect.right, greaterThanOrEqualTo(moreRect.right));
    expect(floatRect.right, greaterThan(rowRect.right - 24));

    final rowDeco = _rowDecoration(tester);
    expect(rowDeco.color, _expectedRowFill(colors));
    expect(rowDeco.color, isNot(colors.raised));
    expect(rowDeco.color, isNot(colors.surface));
    // 行主按钮的 InkWell hover 叠色必须关闭（透明），否则只给左侧内容区再罩一层，
    // 按钮区就会掉成另一截颜色。
    final mainInkWell = tester.widget<InkWell>(
      find
          .descendant(
            of: find.byType(MusicFlowSongRow),
            matching: find.byType(InkWell),
          )
          .first,
    );
    expect(
      mainInkWell.overlayColor?.resolve(<WidgetState>{WidgetState.hovered}),
      Colors.transparent,
    );
    expect(rowDeco.boxShadow, isNotEmpty);
    final rowShadowAlphas = rowDeco.boxShadow!
        .map((shadow) => shadow.color.a)
        .toList();

    // 未悬停按钮时：二次高亮底板完全透明，按钮区与整行同色。
    var tileDeco = _moreDecoration(tester);
    expect(tileDeco.color!.a, 0);
    expect(tileDeco.boxShadow, isNull);

    // 悬停到更多按钮：整行高亮保持，同时按钮底板加深一档形成二次高亮（有颜色，
    // 不是白色表层块）。
    await gesture.moveTo(moreRect.center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final rowDecoOnMore = _rowDecoration(tester);
    expect(rowDecoOnMore.color, _expectedRowFill(colors));
    expect(
      rowDecoOnMore.boxShadow!.map((shadow) => shadow.color.a).toList(),
      rowShadowAlphas,
    );

    tileDeco = _moreDecoration(tester);
    expect(tileDeco.color, _expectedMoreFill(colors));
    expect(tileDeco.color, isNot(colors.surface));
    expect(tileDeco.color, isNot(rowDecoOnMore.color));
    expect(tileDeco.boxShadow, isNull);

    // 按下仍触发更多动作。
    await tester.tap(find.byKey(_moreKey));
    await tester.pump();
    expect(morePressed, 1);

    // 移回行内其它位置（仍在行高亮内）：二次高亮淡出，行高亮保持。
    await gesture.moveTo(tester.getCenter(find.byType(MusicFlowSongRow)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_rowDecoration(tester).color, _expectedRowFill(colors));
    tileDeco = _moreDecoration(tester);
    expect(tileDeco.color!.a, 0);

    // 移出整行：行高亮与阴影一起淡出。
    await gesture.moveTo(Offset.zero);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final settled = _rowDecoration(tester);
    expect(settled.color?.a ?? 0, 0);
    for (final shadow in settled.boxShadow!) {
      expect(shadow.color.a, 0);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('暗色主题下按钮二次高亮仍是比行高亮更深一档的同色系颜色', (tester) async {
    tester.view.physicalSize = const Size(1000, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_harness(onMore: () {}, dark: true));
    final gesture = await _attachMouse(tester);
    addTearDown(gesture.removePointer);
    final colors = _colors(tester);

    await gesture.moveTo(tester.getCenter(find.byType(MusicFlowSongRow)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_rowDecoration(tester).color, _expectedRowFill(colors));

    await gesture.moveTo(tester.getCenter(find.byKey(_moreKey)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final tileDeco = _moreDecoration(tester);
    expect(tileDeco.color, _expectedMoreFill(colors));
    expect(tileDeco.color, isNot(colors.raised));
    expect(tester.takeException(), isNull);
  });

  testWidgets('二次高亮进入/退出中段透明度平滑插值（不闪黑块）', (tester) async {
    tester.view.physicalSize = const Size(1000, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_harness(onMore: () {}));
    final gesture = await _attachMouse(tester);
    addTearDown(gesture.removePointer);

    await gesture.moveTo(tester.getCenter(find.byType(MusicFlowSongRow)));
    await tester.pump();
    final moreCenter = tester.getCenter(find.byKey(_moreKey));
    await gesture.moveTo(moreCenter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));

    final entering = _moreDecoration(tester);
    final enterAlpha = entering.color!.a;
    expect(enterAlpha, greaterThan(0.0));
    expect(enterAlpha, lessThan(1.0));

    await tester.pump(const Duration(milliseconds: 300));
    final full = _moreDecoration(tester);
    expect(full.color!.a, 1.0);

    await gesture.moveTo(tester.getCenter(find.byType(MusicFlowSongRow)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    final leaving = _moreDecoration(tester);
    expect(leaving.color!.a, lessThan(1.0));
    expect(leaving.color!.a, greaterThan(0.0));
    // 底色色相不变，只是透明度在插值。
    expect(leaving.color!.r, full.color!.r);
    expect(leaving.color!.g, full.color!.g);
    expect(leaving.color!.b, full.color!.b);
    expect(tester.takeException(), isNull);
  });
}
