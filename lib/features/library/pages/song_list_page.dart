import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/data/models/search.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/features/library/widgets/windowed_list_view.dart';
import 'package:musicflow_client/features/library/widgets/windowed_paginated_list.dart';
import 'package:musicflow_client/features/player/widgets/song_options_sheet.dart';
import 'package:musicflow_client/features/search/widgets/aggregate_search_results.dart';
import 'package:musicflow_client/features/search/widgets/entity_search_bar.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/library/library_stats_provider.dart';
import 'package:musicflow_client/providers/api/music_provider.dart';
import 'package:musicflow_client/providers/ui/navigation_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/widgets/visible_remote_retry_scope.dart';

/// 歌曲库 —— 窗口化分页加载(对齐主项目前端 useInfiniteList):
/// 渲染层虚拟滚动、数据层按 page/pageSize 分块拉取并剪枝;
/// 排序仅提供后端支持的两种:标题 A-Z / 最近入库。
class SongListPage extends ConsumerStatefulWidget {
  const SongListPage({super.key});

  @override
  ConsumerState<SongListPage> createState() => _SongListPageState();
}

enum _SongSort { titleAsc, recentAdded }

class _SongListPageState extends ConsumerState<SongListPage> {
  _SongSort _sort = _SongSort.titleAsc;
  String _searchQuery = '';

  late final WindowedPaginatedList<Song> _list = WindowedPaginatedList<Song>(
    fetcher: (page, pageSize, query) async {
      final repository = ref.read(musicRepositoryProvider);
      if (repository == null) return (items: <Song>[], total: 0);
      return repository.getSongsPage(
        page,
        pageSize,
        query: query,
        sort: _sort == _SongSort.recentAdded ? 'recentAdded' : '',
      );
    },
  );

  @override
  void initState() {
    super.initState();
    _list.load('');
  }

  void _reload() {
    _list.load(_searchQuery.isEmpty ? '' : _searchQuery);
  }

  Future<void> _showSortSheet() async {
    final loc = AppLocalizations.of(context);
    final selected = await showMusicFlowBottomSheet<_SongSort>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (sheetContext) => MusicFlowBottomSheet(
        title: loc.library_song_sort,
        subtitle: loc.library_sort_sheet_subtitle,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final option in _SongSort.values)
              MusicFlowActionRow(
                icon: option == _sort ? AppIcons.check : AppIcons.sort,
                title: switch (option) {
                  _SongSort.titleAsc => loc.song_sort_title_asc,
                  _SongSort.recentAdded => loc.song_sort_recent_added,
                },
                selected: option == _sort,
                onPressed: () => Navigator.of(sheetContext).pop(option),
              ),
          ],
        ),
      ),
    );
    if (!mounted || selected == null || selected == _sort) return;
    setState(() => _sort = selected);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    // 标题下方只显示本页对应的计数（共多少首歌曲）。
    final countsText = ref
        .watch(libraryCountsProvider)
        .maybeWhen(data: (counts) => counts.songsLabel ?? '', orElse: () => '');

    return VisibleRemoteRetryScope(
      branchIndex: libraryBranchIndex,
      debugLabel: 'song_list_page',
      shouldRetry: (ref) => _list.hasError,
      onRetry: (ref) => _list.retry(),
      child: MusicFlowScaffold(
        topBar: MusicFlowTopBar.back(
          context: context,
          title: loc.library_all_songs,
          subtitle: countsText,
          actions: <Widget>[
            if (_searchQuery.isEmpty)
              MusicFlowIconButton(
                icon: AppIcons.sort,
                label: loc.library_song_sort,
                onPressed: () => unawaited(_showSortSheet()),
              ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            EntitySearchBar(
              query: _searchQuery,
              hintText: loc.library_search_songs,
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
        kind: SearchEntityKind.song,
        query: _searchQuery,
        localBlock: AggregateLocalBlock<Song>(
          fetcher: () async {
            final repository = ref.read(musicRepositoryProvider);
            if (repository == null) {
              return (items: <Song>[], total: 0);
            }
            return repository.getSongsPage(1, 12, query: _searchQuery);
          },
          itemBuilder: (context, song, index) => _buildRow(index, song),
          cacheKey: _searchQuery,
          emptyText: loc.library_local_no_match_songs,
        ),
      );
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1400),
        child: AnimatedBuilder(
          animation: _list,
          builder: (context, _) => WindowedListView<Song>(
            controller: _list,
            placeholderExtent: 72,
            // PF-8：标准字号下行高恒定 64px，走固定主轴长度加速滚动布局；
            // 大字号（行会放开为多行）退回动态测量避免截断。
            itemExtent: MediaQuery.textScalerOf(context).scale(1) <= 1.0
                ? kMusicFlowSongRowHeight
                : null,
            padding: EdgeInsets.only(
              left: context.musicFlowPageHorizontalPadding,
              right: context.musicFlowPageHorizontalPadding,
              top: context.musicFlowSpacing.xs,
              bottom:
                  context.musicFlowSpacing.xxl +
                  context.musicFlowShellBottomObstruction,
            ),
            emptyTitle: loc.library_empty_songs,
            emptyDescription: loc.library_empty_songs_desc,
            itemBuilder: (context, index, item) => _buildRow(index, item!),
          ),
        ),
      ),
    );
  }

  Widget _buildRow(int index, Song song) {
    // 当前播放歌曲 id：识别正在播放的歌曲行（封面叠加跳动竖条）。
    final currentSongId = ref.watch(
      playerProvider.select((state) => state.currentSong?.id),
    );
    return KeyedSubtree(
      key: ValueKey('song-row-${song.id}'),
      child: SongListItem(
        song: song,
        index: index,
        variant: SongListItemVariant.standard,
        isCurrent: song.id == currentSongId,
        contentPadding: EdgeInsetsDirectional.fromSTEB(
          context.musicFlowPageHorizontalPadding,
          context.musicFlowSpacing.xs,
          context.musicFlowPageHorizontalPadding,
          context.musicFlowSpacing.xs,
        ),
        onTap: () async {
          if (_searchQuery.isNotEmpty) {
            // 搜索模式:队列用本地搜索结果(与展示列表一致,至多 12 首),
            // startIndex 指向被点击的这首,保证「点哪首播哪首」。
            await _playFromSearchResults(index, song);
            return;
          }
          // 队列直接取被点行所在的「已加载连续窗口」立即起播。
          // 不可在点击时 getAllSongs() 全量拉库:全部歌曲 15 万+ 首时
          // pageSize=2000 仍有近 80 次串行分页请求与逐页解析,点击后要等
          // 几十秒才有反应、重复点击还会叠加请求,表现为「点播放没反应」;
          // 且整库队列会被播放会话整体序列化落盘,反而拖垮内存与 IO。
          final window = _loadedWindowQueue(index, song);
          await playEffectiveQueue(
            ref,
            window.songs,
            startIndex: window.startIndex,
          );
        },
        onLongPress: () => showSongOptionsSheet(context: context, song: song),
      ),
    );
  }

  /// 被点行所在「已加载连续窗口」→ 起播队列。
  ///
  /// `_list` 按 pageSize=200 分块加载、仅保留视口附近窗口，完整顺序表在
  /// 15540+ 首曲库上无法点一次就整库拉取。这里沿被点行向左右扩展，取
  /// 连续已加载段（分页窗口约束，通常数百首）作为队列，并把 startIndex
  /// 换算成该段内偏移，保证「点哪首播哪首」且零网络等待。
  /// 被点行不在已加载槽位（异常兜底）时退化为单曲队列。
  ({List<Song> songs, int startIndex}) _loadedWindowQueue(
    int index,
    Song song,
  ) {
    final slots = _list.slots;
    final loaded = index >= 0 && index < slots.length ? slots[index] : null;
    if (loaded == null) {
      return (songs: <Song>[song], startIndex: 0);
    }
    var start = index;
    while (start > 0 && slots[start - 1] != null) {
      start--;
    }
    var end = index;
    while (end + 1 < slots.length && slots[end + 1] != null) {
      end++;
    }
    final songs = <Song>[for (var i = start; i <= end; i++) slots[i] as Song];
    return (songs: songs, startIndex: index - start);
  }

  /// 搜索模式下播放:以本地搜索结果构建队列(与搜索页展示的列表一致),
  /// 从被点击的这首开始播。结果为空或拉取失败时退化为单曲播放。
  Future<void> _playFromSearchResults(int index, Song song) async {
    final repository = ref.read(musicRepositoryProvider);
    if (repository == null) {
      await playEffectiveQueue(ref, <Song>[song], startIndex: 0);
      return;
    }
    try {
      final result = await repository.getSongsPage(1, 12, query: _searchQuery);
      if (!mounted) return;
      final searchSongs = result.items;
      if (searchSongs.isEmpty) {
        await playEffectiveQueue(ref, <Song>[song], startIndex: 0);
        return;
      }
      final start = index.clamp(0, searchSongs.length - 1);
      await playEffectiveQueue(ref, searchSongs, startIndex: start);
    } catch (_) {
      if (mounted) {
        await playEffectiveQueue(ref, <Song>[song], startIndex: 0);
      }
    }
  }
}
