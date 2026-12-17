import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/data/models/album.dart';
import 'package:musicflow_client/data/models/search.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/features/search/widgets/aggregate_search_results.dart';
import 'package:musicflow_client/features/search/widgets/entity_search_bar.dart';
import 'package:musicflow_client/features/search/widgets/search_result_card.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/library/library_stats_provider.dart';
import 'package:musicflow_client/providers/api/music_provider.dart';
import 'package:musicflow_client/providers/ui/navigation_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';
import 'package:musicflow_client/widgets/visible_remote_retry_scope.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/features/library/widgets/album_options_sheet.dart';
import 'package:musicflow_client/features/library/widgets/library_collection_components.dart';
import 'package:musicflow_client/features/library/widgets/windowed_list_view.dart';
import 'package:musicflow_client/features/library/widgets/windowed_paginated_list.dart';
import 'package:musicflow_client/features/library/pages/album_detail_page.dart';

/// 专辑库 —— 窗口化分页网格(对齐主项目前端 useCardGrid):
/// 服务端分页 + 虚拟滚动 + 视口渐进式加载,不再一次性拉全量。
class AlbumListPage extends ConsumerStatefulWidget {
  const AlbumListPage({super.key});

  @override
  ConsumerState<AlbumListPage> createState() => _AlbumListPageState();
}

class _AlbumListPageState extends ConsumerState<AlbumListPage> {
  String _searchQuery = '';

  late final WindowedPaginatedList<Album> _list = WindowedPaginatedList<Album>(
    fetcher: (page, pageSize, query) async {
      final repository = ref.read(musicRepositoryProvider);
      if (repository == null) return (items: <Album>[], total: 0);
      return repository.getAlbumsPage(page, pageSize, query: query);
    },
  );

  @override
  void initState() {
    super.initState();
    _list.load('');
  }

  void _reload() => _list.load(_searchQuery);

  /// 播放本地专辑：拉取专辑详情歌曲后统一入口播放。
  Future<void> _playLocalAlbum(WidgetRef ref, Album album) async {
    // [D-054] 修复：详情拉取失败不再成为 unhandled async error，异常进 Logger。
    try {
      final detail = await ref.read(albumDetailProvider(album.id).future);
      final songs = detail?.songs ?? const <Song>[];
      if (songs.isEmpty || !mounted) return;
      await playEffectiveQueue(
        ref,
        songs,
        origin: QueueOrigin(QueueOriginKind.album, album.id),
      );
    } catch (e, st) {
      Logger.error('play local album failed (id=${album.id})', e, st);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    // 标题下方只显示本页对应的计数（共多少张专辑）。
    final countsText = ref
        .watch(libraryCountsProvider)
        .maybeWhen(
          data: (counts) => counts.albumsLabel ?? '',
          orElse: () => '',
        );

    return VisibleRemoteRetryScope(
      branchIndex: libraryBranchIndex,
      debugLabel: 'album_list_page',
      shouldRetry: (ref) => _list.hasError,
      onRetry: (ref) => _list.retry(),
      child: MusicFlowScaffold(
        topBar: MusicFlowTopBar.back(
          context: context,
          title: loc.library_all_albums,
          subtitle: countsText,
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            EntitySearchBar(
              query: _searchQuery,
              hintText: loc.library_search_albums,
              onQueryChanged: (query) {
                setState(() => _searchQuery = query);
                if (query.isEmpty) _reload();
              },
            ),
            SizedBox(height: context.musicFlowSpacing.xs),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    final loc = AppLocalizations.of(context);
    if (_searchQuery.isNotEmpty) {
      // 聚合搜索:本地结果 + 全网结果分块展示(强制聚合,无来源切换)。
      return AggregateSearchResults(
        kind: SearchEntityKind.album,
        query: _searchQuery,
        localBlock: AggregateLocalBlock<Album>(
          fetcher: () async {
            final repository = ref.read(musicRepositoryProvider);
            if (repository == null) {
              return (items: <Album>[], total: 0);
            }
            return repository.getAlbumsPage(1, 12, query: _searchQuery);
          },
          grid: true,
          cacheKey: _searchQuery,
          itemBuilder: (context, album, _) => SearchAlbumCard(
            album: SearchAlbum.fromLocal(album),
            onPlay: () => unawaited(_playLocalAlbum(ref, album)),
            onImport: () {},
            onOpen: () => Navigator.of(context).push<void>(
              MusicFlowPageRoute<void>(
                context: context,
                builder: (_) => AlbumDetailPage(albumId: album.id),
              ),
            ),
            showImport: false, // 本地专辑无需入库
          ),
          emptyText: loc.library_local_no_match_albums,
        ),
      );
    }

    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final targetExtent = textScale >= 1.6 ? 280.0 : 180.0;
    final horizontalPadding = context.musicFlowPageHorizontalPadding;
    final gridWidth = (math.min(1400.0, screenWidth) - horizontalPadding * 2)
        .clamp(1.0, double.infinity);
    final crossAxisCount = math.max(1, (gridWidth / targetExtent).floor());
    final columnSpacing = context.musicFlowSpacing.sm;
    final cellWidth =
        (gridWidth - columnSpacing * (crossAxisCount - 1)) / crossAxisCount;
    // 卡片 = 封面(正方形) + 信息区(名称/艺术家/年份·曲目数) + 上下绘制净空，
    // 预留底部阴影空间避免悬停浮起与阴影被裁剪。
    final mainAxisExtent =
        cellWidth + 96 + (textScale - 1).clamp(0.0, 1.0) * 56;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1400),
        child: AnimatedBuilder(
          animation: _list,
          builder: (context, _) => WindowedListView<Album>(
            controller: _list,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisSpacing: context.musicFlowSpacing.sm,
              crossAxisSpacing: columnSpacing,
              mainAxisExtent: mainAxisExtent,
            ),
            padding: EdgeInsets.only(
              left: context.musicFlowPageHorizontalPadding,
              right: context.musicFlowPageHorizontalPadding,
              top: context.musicFlowSpacing.xs,
              bottom:
                  context.musicFlowSpacing.xxl +
                  context.musicFlowShellBottomObstruction,
            ),
            emptyTitle: loc.library_empty_albums,
            emptyDescription: loc.library_empty_albums_desc,
            emptyIcon: AppIcons.albumOutline,
            itemBuilder: (context, index, album) => _buildTile(index, album!),
          ),
        ),
      ),
    );
  }

  Widget _buildTile(int index, Album album) {
    return MusicFlowAlbumTile(
      key: ValueKey('album-tile-${album.id}'),
      album: album,
      onPressed: () {
        Navigator.of(context).push<void>(
          MusicFlowPageRoute<void>(
            context: context,
            builder: (_) => AlbumDetailPage(albumId: album.id),
          ),
        );
      },
      onLongPress: () =>
          showAlbumOptionsSheet(context: context, ref: ref, album: album),
    );
  }
}
