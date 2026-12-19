import 'dart:ui' show Tristate;

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/hover_float_press_feedback.dart';

void main() {
  final song = Song(
    id: 'song-1',
    title: '这是一首标题很长用于验证窄屏排版的歌曲',
    artist: '星海乐队与远方交响团',
    duration: 247,
    starred: true,
    isPreview: true,
  );

  testWidgets('song row exposes current, favorite, preview, and more states', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var playCount = 0;
    var moreCount = 0;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 800),
                textScaler: TextScaler.linear(2),
              ),
              child: MusicFlowSongRow(
                song: song,
                isCurrent: true,
                onPressed: () => playCount += 1,
                onMorePressed: () => moreCount += 1,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expectHoverFloatCardHasNoPressFeedback(
      tester,
      find.byType(MusicFlowSongRow),
    );

    final rowSemantics = find.bySemanticsLabel(RegExp('正在播放.*已收藏.*试听'));
    final moreSemantics = find.bySemanticsLabel('${song.title}，更多操作');

    expect(rowSemantics, findsOneWidget);
    expect(moreSemantics, findsOneWidget);
    final moreSize = tester.getSize(moreSemantics);
    expect(moreSize.width, greaterThanOrEqualTo(48));
    expect(moreSize.height, greaterThanOrEqualTo(48));
    // 正在播放行：仅保留语义标签，不再在封面叠加竖条。
    expect(find.byIcon(AppIcons.heart), findsOneWidget);
    expect(find.byIcon(AppIcons.cloud), findsOneWidget);
    expect(find.byIcon(AppIcons.more), findsOneWidget);
    final title = tester.widget<Text>(find.text(song.title));
    expect(title.maxLines, isNull);
    expect(title.overflow, TextOverflow.visible);
    expect(tester.takeException(), isNull);

    await tester.tap(rowSemantics);
    await tester.tap(moreSemantics);
    expect((playCount, moreCount), (1, 1));
  });

  testWidgets('正在播放行悬停：只上浮 + 底部外阴影，不二次高亮、封面不动', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: MusicFlowSongRow(
              song: song,
              isCurrent: true,
              onPressed: () {},
              onMorePressed: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    Container floatContainer() => tester.widget<Container>(
      find
          .descendant(
            of: find.byType(MusicFlowHoverFloat),
            matching: find.byType(Container),
          )
          .first,
    );
    BoxDecoration floatDecoration() =>
        floatContainer().decoration! as BoxDecoration;

    final rest = floatDecoration();
    expect(rest.gradient, isA<LinearGradient>(), reason: '正在播放行应有常驻黄色渐变底');
    expect(rest.color, isNull);
    expect(rest.boxShadow, isNull, reason: '阴影由独立外侧阴影层绘制，不垫在渐变底下');
    expect(find.byIcon(AppIcons.play), findsNothing);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();

    await gesture.moveTo(tester.getCenter(find.byType(MusicFlowSongRow)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final hovered = floatDecoration();
    expect(hovered.gradient, rest.gradient, reason: '悬停不得换掉正在播放的高亮底色');
    expect(hovered.color, isNull, reason: '不得叠加第二层悬停底色');
    expect(
      hovered.boxShadow,
      isNull,
      reason: '半透明渐变底不得用普通 BoxDecoration 阴影（会透底压暗整行）',
    );
    expect(
      find.byKey(const Key('music-flow-hover-shadow-outside')),
      findsOneWidget,
      reason: '悬停阴影改由只画卡片外侧的独立阴影层负责',
    );
    expect(
      floatContainer().transform?.getTranslation().y,
      -kMusicFlowHoverLift,
      reason: '正在播放行悬停也要上浮',
    );
    expect(
      find.byIcon(AppIcons.play),
      findsNothing,
      reason: '正在播放行悬停不叠加封面播放遮罩',
    );
    expect(
      find.byKey(const Key('music-flow-song-playing-bars')),
      findsOneWidget,
      reason: '悬停时左侧仍显示正在播放跳动条',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy row maps its long-press menu to a visible more target', (
    tester,
  ) async {
    var menuCount = 0;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: SongListItem(
              song: song,
              index: 4,
              variant: SongListItemVariant.albumTrack,
              onTap: () {},
              onLongPress: () => menuCount += 1,
            ),
          ),
        ),
      ),
    );

    expect(find.text('5'), findsOneWidget);
    final moreSemantics = find.bySemanticsLabel('${song.title}，更多操作');
    expect(moreSemantics, findsOneWidget);
    final moreSize = tester.getSize(moreSemantics);
    expect(moreSize.width, greaterThanOrEqualTo(48));
    expect(moreSize.height, greaterThanOrEqualTo(48));

    await tester.tap(moreSemantics);
    expect(menuCount, 1);
  });

  testWidgets('a menu-only row keeps static content at full emphasis', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: MusicFlowSongRow(song: song, onMorePressed: () {}),
          ),
        ),
      ),
    );

    final rowSemantics = find.bySemanticsLabel(
      RegExp('${song.title}.*已收藏.*试听'),
    );
    final rowData = tester.getSemantics(rowSemantics).getSemanticsData();
    expect(rowData.flagsCollection.isButton, isFalse);
    expect(
      find.ancestor(
        of: find.text(song.title),
        matching: find.byType(AnimatedOpacity),
      ),
      findsNothing,
    );
    expect(find.bySemanticsLabel('${song.title}，更多操作'), findsOneWidget);
  });

  testWidgets('selection mode exposes selected state and replaces playback', (
    tester,
  ) async {
    var playCount = 0;
    var menuCount = 0;
    var toggleCount = 0;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: MusicFlowSongRow(
              song: song,
              selectionMode: true,
              selected: true,
              onPressed: () => playCount += 1,
              onLongPress: () => menuCount += 1,
              onMorePressed: () => menuCount += 1,
              onToggleSelected: () => toggleCount += 1,
            ),
          ),
        ),
      ),
    );

    final row = find.bySemanticsLabel(RegExp('^${RegExp.escape(song.title)}，'));
    final toggle = find.bySemanticsLabel('取消选择 ${song.title}');
    expect(row, findsOneWidget);
    expect(toggle, findsOneWidget);
    expect(
      tester.getSemantics(row).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    expect(find.bySemanticsLabel('${song.title}，更多操作'), findsNothing);

    await tester.tap(row);
    await tester.tap(toggle);
    expect(toggleCount, 2);
    expect(playCount, 0);
    expect(menuCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('top-rank variant uses an explicit rank', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.dark(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: MusicFlowSongRow(
              song: song,
              variant: MusicFlowSongRowVariant.topRank,
              rank: 2,
              onPressed: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
