import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/data/models/genre.dart';
import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/features/library/pages/keyword_detail_page.dart';
import 'package:musicflow_client/features/library/pages/style_page.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/library/style_provider.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';

const KeywordItem _kw = KeywordItem(
  id: 'kw-1',
  raw: '抖音',
  name: '抖音',
  playlistCount: 2,
  songCount: 10,
  roamPlaylistId: 'pl-kw-1',
);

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
  await drain(tester);
}

Future<void> drain(WidgetTester tester, {int frames = 12}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('风格页:展示流派 chips 与关键词 chips(含 0 计数)', (tester) async {
    await pumpPage(
      tester,
      const StylePage(),
      overrides: <Override>[
        genresProvider.overrideWith(
          (Ref ref) async => const <GenreItem>[
            GenreItem(id: 'g1', name: '摇滚', songCount: 12),
          ],
        ),
        keywordsProvider.overrideWith(
          (Ref ref) async => <KeywordItem>[
            _kw,
            const KeywordItem(
              id: 'kw-2',
              raw: '学习',
              name: '学习',
              playlistCount: 0,
              songCount: 0,
              roamPlaylistId: 'pl-kw-2',
            ),
          ],
        ),
      ],
    );

    expect(find.text('流派'), findsOneWidget);
    expect(find.text('类合歌单'), findsOneWidget);
    expect(find.text('摇滚'), findsOneWidget);
    expect(find.text('12 首'), findsOneWidget);
    expect(find.text('抖音'), findsOneWidget);
    expect(find.text('2 个歌单'), findsOneWidget);
    // 0 计数的关键词仍显示 chips
    expect(find.text('学习'), findsOneWidget);
    expect(find.text('0 个歌单'), findsOneWidget);
    // 未选流派时不再渲染占半页的引导空态遮挡物,chips 区占满页面。
    expect(find.text('选择流派查看歌曲，选择类合歌单查看歌单'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('风格页:插件停用/无关键词时关键词区整块隐藏', (tester) async {
    await pumpPage(
      tester,
      const StylePage(),
      overrides: <Override>[
        genresProvider.overrideWith(
          (Ref ref) async => const <GenreItem>[
            GenreItem(id: 'g1', name: '摇滚', songCount: 12),
          ],
        ),
        keywordsProvider.overrideWith(
          (Ref ref) async => const <KeywordItem>[],
        ),
      ],
    );

    expect(find.text('流派'), findsOneWidget);
    expect(find.text('类合歌单'), findsNothing);
    expect(find.text('抖音'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('风格页:点关键词 → 进入关键词详情页,只显示命中歌单不显示歌曲', (tester) async {
    await pumpPage(
      tester,
      const StylePage(),
      overrides: <Override>[
        genresProvider.overrideWith(
          (Ref ref) async => const <GenreItem>[
            GenreItem(id: 'g1', name: '摇滚', songCount: 12),
          ],
        ),
        keywordsProvider.overrideWith(
          (Ref ref) async => <KeywordItem>[_kw],
        ),
        keywordPlaylistsProvider.overrideWith((
          Ref ref,
          KeywordPlaylistsQuery q,
        ) async {
          return KeywordPlaylistsPage(
            keyword: _kw,
            total: 1,
            page: q.page,
            pageSize: q.pageSize,
            items: const <KeywordPlaylistItem>[
              KeywordPlaylistItem(id: 'pl-a', name: '抖音神曲合集', songCount: 8),
            ],
          );
        }),
      ],
    );

    expect(find.byType(KeywordDetailPage), findsNothing);
    await tester.tap(find.text('抖音'));
    await drain(tester);

    expect(find.byType(KeywordDetailPage), findsOneWidget);
    expect(find.text('随机漫游'), findsOneWidget);
    expect(find.text('抖音神曲合集'), findsOneWidget);
    // 详情页只列歌单,不出现歌曲行。
    expect(find.byType(SongListItem), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关键词详情页:分页只加载首屏,点「加载更多」追加下一页', (tester) async {
    final requestedPages = <int>[];
    await pumpPage(
      tester,
      const KeywordDetailPage(
        keywordId: 'kw-1',
        initialName: '抖音',
        initialPlaylistCount: 2,
      ),
      overrides: <Override>[
        keywordPlaylistsProvider.overrideWith((
          Ref ref,
          KeywordPlaylistsQuery q,
        ) async {
          requestedPages.add(q.page);
          return KeywordPlaylistsPage(
            keyword: _kw,
            total: 2,
            page: q.page,
            pageSize: q.pageSize,
            items: q.page == 1
                ? const <KeywordPlaylistItem>[
                    KeywordPlaylistItem(id: 'pl-a', name: '第一页歌单', songCount: 8),
                  ]
                : const <KeywordPlaylistItem>[
                    KeywordPlaylistItem(id: 'pl-b', name: '第二页歌单', songCount: 6),
                  ],
          );
        }),
      ],
    );

    expect(requestedPages, <int>[1]);
    expect(find.text('第一页歌单'), findsOneWidget);
    expect(find.text('第二页歌单'), findsNothing);
    expect(find.text('加载更多'), findsOneWidget);

    await tester.tap(find.text('加载更多'));
    await drain(tester);

    expect(requestedPages, <int>[1, 2]);
    expect(find.text('第一页歌单'), findsOneWidget);
    expect(find.text('第二页歌单'), findsOneWidget);
    expect(find.text('加载更多'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关键词详情页:空结果展示空态', (tester) async {
    await pumpPage(
      tester,
      const KeywordDetailPage(keywordId: 'kw-1', initialName: '抖音'),
      overrides: <Override>[
        keywordPlaylistsProvider.overrideWith((
          Ref ref,
          KeywordPlaylistsQuery q,
        ) async {
          return const KeywordPlaylistsPage.empty();
        }),
      ],
    );

    expect(find.text('暂无匹配歌单'), findsOneWidget);
    expect(find.text('随机漫游'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
