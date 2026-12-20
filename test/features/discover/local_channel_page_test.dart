import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/data/models/recommend.dart';
import 'package:musicflow_client/features/discover/discover_page_support.dart';
import 'package:musicflow_client/features/discover/pages/local_channel_page.dart';
import 'package:musicflow_client/features/library/pages/keyword_detail_page.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/library/recommend_provider.dart';
import 'package:musicflow_client/providers/library/style_provider.dart';

Future<void> pumpPage(
  WidgetTester tester,
  Widget home, {
  List<Override> overrides = const <Override>[],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(900, 1200);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: AppTheme.light(),
        locale: const Locale('zh', 'CN'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: home,
      ),
    ),
  );
  await tester.pump();
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

LocalRecommendChannel _keywordChannel({
  String pluginId = 'keyword-roam',
  List<LocalRecommendPlaylist>? playlists,
}) => LocalRecommendChannel(
  source: 'keyword',
  pluginId: pluginId,
  name: '类合歌单',
  count: 1,
  playlists:
      playlists ??
      <LocalRecommendPlaylist>[
        LocalRecommendPlaylist(
          id: 'pl-kw-abc',
          name: '抖音',
          songCount: 10,
          kind: 'keyword',
          playlistCount: 2,
        ),
      ],
);

void main() {
  group('effectiveChannelPluginId', () {
    test('优先用后端透传 pluginId', () {
      expect(
        effectiveChannelPluginId(
          LocalRecommendChannel(
            source: 'qq',
            pluginId: 'qq-chart',
            name: 'QQ音乐榜单',
            count: 0,
            playlists: <LocalRecommendPlaylist>[],
          ),
        ),
        'qq-chart',
      );
    });

    test('旧缓存缺失 pluginId 时按 source/名称推断', () {
      expect(
        effectiveChannelPluginId(
          LocalRecommendChannel(
            source: 'keyword',
            name: '类合歌单',
            count: 0,
            playlists: <LocalRecommendPlaylist>[],
          ),
        ),
        'keyword-roam',
      );
      expect(
        effectiveChannelPluginId(
          LocalRecommendChannel(
            source: 'qq',
            name: 'QQ音乐榜单',
            subtag: '每日更新',
            count: 0,
            playlists: <LocalRecommendPlaylist>[],
          ),
        ),
        'qq-chart',
      );
      expect(
        effectiveChannelPluginId(
          LocalRecommendChannel(
            source: 'apple',
            name: 'Apple Music榜单',
            subtag: '每日更新',
            count: 0,
            playlists: <LocalRecommendPlaylist>[],
          ),
        ),
        'apple-music',
      );
      expect(
        effectiveChannelPluginId(
          LocalRecommendChannel(
            source: 'qq',
            name: 'QQ音乐',
            count: 0,
            playlists: <LocalRecommendPlaylist>[],
          ),
        ),
        'local-random-recommend',
      );
    });
  });

  testWidgets('频道页·类合歌单:展示后端全量歌单列表与卡片文案,点卡片进关键词详情页', (tester) async {
    final fullChannel = LocalRecommendChannel(
      source: 'keyword',
      pluginId: 'keyword-roam',
      name: '类合歌单',
      count: 2,
      playlists: <LocalRecommendPlaylist>[
        LocalRecommendPlaylist(
          id: 'pl-kw-abc',
          name: '抖音',
          songCount: 10,
          kind: 'keyword',
          playlistCount: 2,
        ),
        LocalRecommendPlaylist(
          id: 'pl-kw-zero',
          name: '学习',
          songCount: 0,
          kind: 'keyword',
          playlistCount: 0,
        ),
      ],
    );
    const kw = KeywordItem(
      id: 'kw-abc',
      raw: '抖音',
      name: '抖音',
      playlistCount: 2,
      songCount: 10,
      roamPlaylistId: 'pl-kw-abc',
    );

    await pumpPage(
      tester,
      LocalChannelPage(channel: _keywordChannel()),
      overrides: <Override>[
        localChannelProvider.overrideWith((Ref ref, LocalChannelQuery q) async {
          expect(q.pluginId, 'keyword-roam');
          expect(q.source, 'keyword');
          return fullChannel;
        }),
        keywordPlaylistsProvider.overrideWith((
          Ref ref,
          KeywordPlaylistsQuery q,
        ) async {
          return const KeywordPlaylistsPage(
            keyword: kw,
            total: 1,
            page: 1,
            pageSize: 25,
            items: <KeywordPlaylistItem>[
              KeywordPlaylistItem(id: 'pl-hit', name: '抖音热歌合集', songCount: 8),
            ],
          );
        }),
      ],
    );

    // 顶栏标题 + 歌单总数(不截断)
    expect(find.text('类合歌单'), findsOneWidget);
    expect(find.text('2 个歌单'), findsOneWidget);
    // 全部类合歌单卡片(含 0 歌单)
    expect(find.text('抖音'), findsOneWidget);
    expect(find.text('2 个歌单 · 10 首'), findsOneWidget);
    expect(find.text('学习'), findsOneWidget);
    expect(find.text('0 个歌单 · 0 首'), findsOneWidget);

    await tester.tap(find.text('抖音'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(KeywordDetailPage), findsOneWidget);
    expect(find.text('抖音热歌合集'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('频道页·榜单:展示该榜单插件全部榜单,标题带 subtag', (tester) async {
    final channel = LocalRecommendChannel(
      source: 'qq',
      pluginId: 'qq-chart',
      name: 'QQ音乐榜单',
      subtag: '每日更新',
      count: 3,
      playlists: <LocalRecommendPlaylist>[
        LocalRecommendPlaylist(id: 'pl-qq-chart-26', name: '飙升榜', songCount: 100),
      ],
    );
    final full = LocalRecommendChannel(
      source: 'qq',
      pluginId: 'qq-chart',
      name: 'QQ音乐榜单',
      subtag: '每日更新',
      count: 3,
      playlists: <LocalRecommendPlaylist>[
        LocalRecommendPlaylist(id: 'pl-qq-chart-26', name: '飙升榜', songCount: 100),
        LocalRecommendPlaylist(id: 'pl-qq-chart-27', name: '热歌榜', songCount: 99),
        LocalRecommendPlaylist(id: 'pl-qq-chart-28', name: '新歌榜', songCount: 98),
      ],
    );

    await pumpPage(
      tester,
      LocalChannelPage(channel: channel),
      overrides: <Override>[
        localChannelProvider.overrideWith((Ref ref, LocalChannelQuery q) async {
          expect(q.pluginId, 'qq-chart');
          expect(q.source, 'qq');
          return full;
        }),
      ],
    );

    expect(find.text('QQ音乐榜单·每日更新'), findsOneWidget);
    expect(find.text('3 个歌单'), findsOneWidget);
    expect(find.text('飙升榜'), findsOneWidget);
    expect(find.text('热歌榜'), findsOneWidget);
    expect(find.text('新歌榜'), findsOneWidget);
    expect(find.text('100 首'), findsOneWidget);
    expect(find.text('99 首'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('频道页:空频道展示空态', (tester) async {
    await pumpPage(
      tester,
      LocalChannelPage(channel: _keywordChannel(playlists: const [])),
      overrides: <Override>[
        localChannelProvider.overrideWith((Ref ref, LocalChannelQuery q) async {
          return LocalRecommendChannel(
            source: q.source,
            pluginId: q.pluginId,
            name: '',
            count: 0,
            playlists: <LocalRecommendPlaylist>[],
          );
        }),
      ],
    );

    expect(find.text('该频道暂无歌单'), findsOneWidget);
    expect(find.text('稍后再来看看'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('频道页:远程失败且无缓存时展示错误态与重试', (tester) async {
    await pumpPage(
      tester,
      LocalChannelPage(channel: _keywordChannel()),
      overrides: <Override>[
        localChannelProvider.overrideWith(
          (Ref ref, LocalChannelQuery q) async => throw Exception('down'),
        ),
        localChannelLoadFailedProvider.overrideWith((ref) => true),
      ],
    );

    expect(find.text('歌单加载失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
