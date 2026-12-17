import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/features/discover/widgets/discover_media_widgets.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/widgets/now_playing_bars.dart';
import 'package:musicflow_client/widgets/now_playing_ring.dart';

void main() {
  // 回归：播放中的歌单卡片不再在封面右下角叠加三条竖线
  // （NowPlayingCoverOverlay），改为封面外沿的流动光圈（NowPlayingRing）；
  // 原来的右下角半透明播放按钮保持显示，不再因为「正在播放」被隐藏。
  group('DiscoverPlaylistCard cover overlays:', () {
    Future<void> pumpCard(
      WidgetTester tester, {
      required bool isNowPlaying,
      VoidCallback? onPlay,
    }) async {
      // 强制 390 宽 compact 屏：_PlaylistCoverPlayButton 在 compact 常驻显示，
      // 在 medium/expanded 仅 hover 才显。
      await tester.binding.setSurfaceSize(const Size(390, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            effectiveIsPlayingProvider.overrideWith((ref) => isNowPlaying),
          ],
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
      expect(find.byType(NowPlayingRing), findsNothing);
      expect(find.byType(NowPlayingCoverOverlay), findsNothing);
    });

    testWidgets(
      'shows ring and keeps cover play button when currently playing',
      (tester) async {
        await pumpCard(tester, isNowPlaying: true, onPlay: () {});

        // 正在播放：外沿光圈出现，右下角不再有竖条。
        expect(find.byType(NowPlayingRing), findsOneWidget);
        expect(find.byType(NowPlayingCoverOverlay), findsNothing);
        // 播放按钮恢复常驻，不再与播放中标记互斥。
        expect(find.byType(MusicFlowIconButton), findsOneWidget);
        expect(find.byIcon(AppIcons.play), findsOneWidget);
      },
    );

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
        // onPlay=null 仍可能显示播放中标记(由上游决定是否传 isNowPlaying)。
        expect(find.byType(NowPlayingRing), findsOneWidget);
      },
    );
  });
}
