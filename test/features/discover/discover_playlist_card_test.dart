import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/features/discover/widgets/discover_media_widgets.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';

void main() {
  // 回归：播放中的歌单卡片不再使用流动光圈，也不叠加竖条；
  // 右下角播放按钮改为常亮显示的暂停/继续按钮（桌面端不依赖悬停）。
  group('DiscoverPlaylistCard cover overlays:', () {
    Future<void> pumpCard(
      WidgetTester tester, {
      required bool isNowPlaying,
      bool isPlaying = false,
      VoidCallback? onPlay,
      VoidCallback? onTogglePlayback,
      Size surfaceSize = const Size(1200, 1400),
    }) async {
      await tester.binding.setSurfaceSize(surfaceSize);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.light(),
            locale: const Locale('zh', 'CN'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: Center(
                child: DiscoverPlaylistCard(
                  title: '正在播放的歌单',
                  // 不指定 coverArtId/coverUrl → 占位图标分支,不触发网络封面,
                  // 让 widget 测试独立于 CoverArtImage 的副作用。
                  onPressed: () {},
                  onPlay: onPlay,
                  isNowPlaying: isNowPlaying,
                  isPlaying: isPlaying,
                  onTogglePlayback: onTogglePlayback,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('shows cover play button when not currently playing', (
      tester,
    ) async {
      await pumpCard(tester, isNowPlaying: false, onPlay: () {});

      expect(find.byType(MusicFlowIconButton), findsOneWidget);
      expect(find.byIcon(AppIcons.play), findsOneWidget);
    });

    testWidgets(
      'shows always-lit pause button on desktop when currently playing',
      (tester) async {
        var toggles = 0;
        await pumpCard(
          tester,
          isNowPlaying: true,
          isPlaying: true,
          onPlay: () {},
          onTogglePlayback: () => toggles++,
        );

        // 暂停按钮常亮可点（桌面端未悬停也可见）。
        expect(find.byIcon(AppIcons.pause), findsOneWidget);
        final opacity = tester.widget<AnimatedOpacity>(
          find
              .ancestor(
                of: find.byType(MusicFlowIconButton),
                matching: find.byType(AnimatedOpacity),
              )
              .first,
        );
        expect(opacity.opacity, 1);
        await tester.tap(find.byIcon(AppIcons.pause));
        expect(toggles, 1);
      },
    );

    testWidgets('paused playing card shows play icon in toggle mode', (
      tester,
    ) async {
      var toggles = 0;
      await pumpCard(
        tester,
        isNowPlaying: true,
        isPlaying: false,
        onPlay: () {},
        onTogglePlayback: () => toggles++,
      );

      expect(find.byIcon(AppIcons.play), findsOneWidget);
      await tester.tap(find.byIcon(AppIcons.play));
      expect(toggles, 1);
    });

    testWidgets('playing state is announced in card semantics', (tester) async {
      await pumpCard(tester, isNowPlaying: true, onPlay: null);

      final labels = tester
          .widgetList<Semantics>(find.byType(Semantics))
          .map((s) => s.properties.label ?? '');
      expect(labels.any((label) => label.contains('正在播放')), isTrue);
    });

    testWidgets(
      'omits play button entirely when onPlay is null in either state',
      (tester) async {
        await pumpCard(tester, isNowPlaying: false, onPlay: null);
        expect(find.byType(MusicFlowIconButton), findsNothing);

        await pumpCard(tester, isNowPlaying: true, onPlay: null);
        expect(find.byType(MusicFlowIconButton), findsNothing);
      },
    );
  });
}
