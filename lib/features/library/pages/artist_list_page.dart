import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/data/models/artist.dart';
import 'package:musicflow_client/data/models/search.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/features/search/widgets/aggregate_search_results.dart';
import 'package:musicflow_client/features/search/widgets/entity_search_bar.dart';
import 'package:musicflow_client/features/search/widgets/search_result_card.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/library/library_stats_provider.dart';
import 'package:musicflow_client/providers/api/music_provider.dart';
import 'package:musicflow_client/providers/ui/navigation_provider.dart';
import 'package:musicflow_client/widgets/visible_remote_retry_scope.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/features/library/widgets/artist_options_sheet.dart';
import 'package:musicflow_client/features/library/widgets/library_collection_components.dart';
import 'package:musicflow_client/features/library/widgets/windowed_list_view.dart';
import 'package:musicflow_client/features/library/widgets/windowed_paginated_list.dart';
import 'package:musicflow_client/features/library/pages/artist_detail_page.dart';

/// 艺术家库 —— 窗口化分页列表(对齐主项目前端 useInfiniteList)。
class ArtistListPage extends ConsumerStatefulWidget {
  const ArtistListPage({super.key});

  @override
  ConsumerState<ArtistListPage> createState() => _ArtistListPageState();
}

class _ArtistListPageState extends ConsumerState<ArtistListPage> {
  String _searchQuery = '';

  late final WindowedPaginatedList<Artist> _list =
      WindowedPaginatedList<Artist>(
        fetcher: (page, pageSize, query) async {
          final repository = ref.read(musicRepositoryProvider);
          if (repository == null) return (items: <Artist>[], total: 0);
          return repository.getArtistsPage(page, pageSize, query: query);
        },
      );

  @override
  void initState() {
    super.initState();
    _list.load('');
  }

  /// 播放本地歌手歌曲：拉取歌手详情歌曲后统一入口播放。
  Future<void> _playLocalArtist(WidgetRef ref, Artist artist) async {
    // [D-054] 修复：详情拉取失败不再成为 unhandled async error，
    // 异常原文进 Logger（页面无既有 toast 机制，暂不做 UI 反馈）。
    try {
      final detail = await ref.read(artistDetailProvider(artist.id).future);
      final songs = detail?.songs ?? const <Song>[];
      if (songs.isEmpty || !mounted) return;
      await playEffectiveQueue(ref, songs);
    } catch (e, st) {
      Logger.error('play local artist failed (id=${artist.id})', e, st);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    // 标题下方只显示本页对应的计数（共多少名艺人）。
    final countsText = ref
        .watch(libraryCountsProvider)
        .maybeWhen(
          data: (counts) => counts.artistsLabel ?? '',
          orElse: () => '',
        );

    return VisibleRemoteRetryScope(
      branchIndex: libraryBranchIndex,
      debugLabel: 'artist_list_page',
      shouldRetry: (ref) => _list.hasError,
      onRetry: (ref) => _list.retry(),
      child: MusicFlowScaffold(
        topBar: MusicFlowTopBar.back(
          context: context,
          title: loc.library_all_artists,
          subtitle: countsText,
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            EntitySearchBar(
              query: _searchQuery,
              hintText: loc.library_search_artists,
              onQueryChanged: (query) {
                setState(() => _searchQuery = query);
                if (query.isEmpty) _list.load('');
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
        kind: SearchEntityKind.artist,
        query: _searchQuery,
        localBlock: AggregateLocalBlock<Artist>(
          fetcher: () async {
            final repository = ref.read(musicRepositoryProvider);
            if (repository == null) {
              return (items: <Artist>[], total: 0);
            }
            return repository.getArtistsPage(1, 12, query: _searchQuery);
          },
          grid: true,
          cacheKey: _searchQuery,
          itemBuilder: (context, artist, _) => SearchArtistCard(
            artist: SearchArtist.fromLocal(artist),
            onPlay: () => unawaited(_playLocalArtist(ref, artist)),
            onOpen: () => Navigator.of(context).push<void>(
              MusicFlowPageRoute<void>(
                context: context,
                builder: (_) => ArtistDetailPage(artistId: artist.id),
              ),
            ),
          ),
          emptyText: loc.library_local_no_match_artists,
        ),
      );
    }

    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1400),
        child: AnimatedBuilder(
          animation: _list,
          builder: (context, _) => WindowedListView<Artist>(
            controller: _list,
            // 与 MF 艺术家页一致：卡片网格（圆形头像 + 名称 + 专辑数），
            // 整卡悬停浮起并带底部阴影。
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 190,
              mainAxisExtent: 224 + (textScale - 1).clamp(0.0, 1.5) * 48,
              mainAxisSpacing: context.musicFlowSpacing.sm,
              crossAxisSpacing: context.musicFlowSpacing.sm,
            ),
            padding: EdgeInsets.only(
              left: context.musicFlowPageHorizontalPadding,
              right: context.musicFlowPageHorizontalPadding,
              top: context.musicFlowSpacing.xs,
              bottom:
                  context.musicFlowSpacing.xxl +
                  context.musicFlowShellBottomObstruction,
            ),
            emptyTitle: loc.library_empty_artists,
            emptyDescription: loc.library_empty_artists_desc,
            emptyIcon: AppIcons.profile,
            itemBuilder: (context, index, artist) => MusicFlowArtistTile(
              key: ValueKey('artist-row-${artist!.id}'),
              artist: artist,
              onPressed: () => Navigator.of(context).push<void>(
                MusicFlowPageRoute<void>(
                  context: context,
                  builder: (_) => ArtistDetailPage(artistId: artist.id),
                ),
              ),
              onLongPress: () => showArtistOptionsSheet(
                context: context,
                ref: ref,
                artist: artist,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
