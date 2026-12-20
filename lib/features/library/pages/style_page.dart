import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/data/models/genre.dart';
import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/features/discover/discover_page_support.dart';
import 'package:musicflow_client/features/discover/widgets/discover_playlist_widgets.dart';
import 'package:musicflow_client/features/library/pages/keyword_detail_page.dart';
import 'package:musicflow_client/features/library/widgets/windowed_list_view.dart';
import 'package:musicflow_client/features/library/widgets/windowed_paginated_list.dart';
import 'package:musicflow_client/features/player/widgets/song_options_sheet.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/api/music_provider.dart';
import 'package:musicflow_client/providers/library/style_provider.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';

enum _StyleTab { keywords, tags }

/// 「风格」页:两个子标题「类合歌单 | 音乐标签」。
///
/// - 类合歌单(默认):全部类合歌单卡片网格(与首页类合歌单分区同源、按缓存优先
///   SWR 加载),点封面 = 随机漫游,点卡片 = 进类合歌单详情页(命中歌单列表);
/// - 音乐标签:流派 chips,选中后下方展示该流派歌曲列表(服务端按 genre 过滤 +
///   窗口化分页);
/// - 插件停用/无条目时类合歌单页展示空态(入口保留,不整块隐藏)。
class StylePage extends ConsumerStatefulWidget {
  const StylePage({super.key});

  @override
  ConsumerState<StylePage> createState() => _StylePageState();
}

class _StylePageState extends ConsumerState<StylePage> {
  _StyleTab _tab = _StyleTab.keywords;
  String? _genre;

  late final WindowedPaginatedList<Song> _list = WindowedPaginatedList<Song>(
    fetcher: (page, pageSize, query) async {
      final repository = ref.read(musicRepositoryProvider);
      if (repository == null) return (items: <Song>[], total: 0);
      return repository.getSongsPage(
        page,
        pageSize,
        query: query,
        genre: _genre ?? '',
      );
    },
  );

  void _selectGenre(String name) {
    // 再次点击已选流派 → 取消选中(回到提示态)。
    if (_genre == name) {
      setState(() => _genre = null);
      return;
    }
    setState(() => _genre = name);
    _list.load('');
  }

  void _openKeyword(KeywordItem keyword) {
    openKeywordDetailPage(
      context,
      roamPlaylistId: keyword.roamPlaylistId.isNotEmpty
          ? keyword.roamPlaylistId
          : keyword.id,
      name: keyword.name,
      playlistCount: keyword.playlistCount,
      coverArt: keyword.coverArt,
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final genresAsync = ref.watch(genresProvider);

    return MusicFlowScaffold(
      topBar: MusicFlowTopBar.back(
        context: context,
        title: loc.style_title,
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _tabBar(loc),
              Expanded(
                child: _tab == _StyleTab.keywords
                    ? _keywordsTab(loc)
                    : _tagsTab(loc, genresAsync),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 子标题切换条:类合歌单 | 音乐标签(下划线选中态)。
  Widget _tabBar(AppLocalizations loc) {
    final colors = context.musicFlowColors;
    final spacing = context.musicFlowSpacing;
    final typography = context.musicFlowTypography;

    Widget tab({
      required String keyName,
      required String label,
      required bool selected,
      required VoidCallback onPressed,
    }) {
      return MusicFlowPressable(
        key: ValueKey<String>(keyName),
        semanticLabel: label,
        selected: selected,
        onPressed: onPressed,
        borderRadius: context.musicFlowRadii.control,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(2, 10, 2, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                label,
                style: typography.title.copyWith(
                  color: selected ? colors.accent : colors.muted,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              SizedBox(height: spacing.xxs),
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                height: 2,
                width: 22,
                decoration: BoxDecoration(
                  color: selected ? colors.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        context.musicFlowPageHorizontalPadding,
        spacing.xxs,
        context.musicFlowPageHorizontalPadding,
        spacing.xs,
      ),
      child: Row(
        children: <Widget>[
          tab(
            keyName: 'style-tab-keywords',
            label: loc.style_keywords_title,
            selected: _tab == _StyleTab.keywords,
            onPressed: () => setState(() => _tab = _StyleTab.keywords),
          ),
          SizedBox(width: spacing.lg),
          tab(
            keyName: 'style-tab-tags',
            label: loc.style_genres_title,
            selected: _tab == _StyleTab.tags,
            onPressed: () => setState(() => _tab = _StyleTab.tags),
          ),
        ],
      ),
    );
  }

  /// 类合歌单子页:全部类合歌单卡片网格。
  Widget _keywordsTab(AppLocalizations loc) {
    final keywordsAsync = ref.watch(styleKeywordsProvider);
    final loadFailed = ref.watch(styleKeywordsLoadFailedProvider);
    final keywords = keywordsAsync.valueOrNull;
    if (keywords == null) {
      if (loadFailed) return _keywordsErrorState(loc);
      return const Center(child: CircularProgressIndicator());
    }
    if (keywords.isEmpty) {
      if (loadFailed) return _keywordsErrorState(loc);
      return MusicFlowEmptyState(
        icon: AppIcons.playlist,
        title: loc.style_keywords_empty,
        description: loc.style_keywords_empty_desc,
      );
    }
    final queueOrigin = ref.watch(queueOriginProvider);
    final isPlaying = (queueOrigin?.isPlaylist ?? false)
        ? ref.watch(effectiveIsPlayingProvider)
        : false;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final spacing = context.musicFlowSpacing.md;
        final hpad = context.musicFlowPageHorizontalPadding;
        final avail = (constraints.maxWidth - hpad * 2).clamp(0.0, 1400.0);
        const minTile = 150.0;
        final columns = (avail / (minTile + spacing)).floor().clamp(2, 10);
        final tileWidth = (avail - spacing * (columns - 1)) / columns;
        final tileExtent =
            tileWidth + 64 + ((scale - 1) * 24).clamp(0.0, 48.0);
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(
            hpad,
            context.musicFlowSpacing.xs,
            hpad,
            context.musicFlowSpacing.xxl +
                context.musicFlowShellBottomObstruction,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: spacing,
            mainAxisSpacing: spacing,
            mainAxisExtent: tileExtent,
          ),
          itemCount: keywords.length,
          itemBuilder: (context, index) {
            final k = keywords[index];
            return DiscoverPlaylistCard(
              width: tileWidth,
              title: k.name,
              subtitle:
                  '${loc.style_keyword_playlists_count('${k.playlistCount}')} · ${loc.style_songs_count('${k.songCount}')}',
              coverArtId: k.coverArt,
              alwaysFresh: true,
              isNowPlaying:
                  queueOrigin?.matchesPlaylist(k.roamPlaylistId) ?? false,
              isPlaying: isPlaying,
              onTogglePlayback: () => toggleEffectivePlayback(ref),
              onPlay: k.playlistCount > 0
                  ? () => playKeywordRoam(
                        ref,
                        k.roamPlaylistId,
                        coverArtId: k.coverArt,
                        playlistName: k.name,
                      )
                  : null,
              onPressed: () => _openKeyword(k),
            );
          },
        );
      },
    );
  }

  Widget _keywordsErrorState(AppLocalizations loc) {
    return MusicFlowEmptyState(
      icon: AppIcons.cloudOff,
      title: loc.style_playlists_load_failed,
      description: loc.core_network_error,
      actionLabel: loc.widgets_retry,
      onAction: () => ref.invalidate(styleKeywordsProvider),
    );
  }

  /// 音乐标签子页:流派 chips +(选中流派后)歌曲列表。
  Widget _tagsTab(
    AppLocalizations loc,
    AsyncValue<List<GenreItem>> genresAsync,
  ) {
    final maxChipHeight = MediaQuery.sizeOf(context).height * 0.42;
    final chipsPane = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        context.musicFlowPageHorizontalPadding,
        context.musicFlowSpacing.xs,
        context.musicFlowPageHorizontalPadding,
        context.musicFlowSpacing.xs,
      ),
      child: _genresSection(loc: loc, genresAsync: genresAsync),
    );
    // 未选流派时 chips 区占满整页(不再在下半部渲染引导空态遮挡);
    // 选定流派后 chips 区收为上方固定高度滚动区,下方展示该流派歌曲列表。
    if (_genre == null) {
      return Align(alignment: Alignment.topCenter, child: chipsPane);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxChipHeight),
          child: chipsPane,
        ),
        Expanded(child: _songList(loc)),
      ],
    );
  }

  Widget _genresSection({
    required AppLocalizations loc,
    required AsyncValue<List<GenreItem>> genresAsync,
  }) {
    final genres = genresAsync.valueOrNull;
    if (genres == null && !genresAsync.hasError) {
      // 首次加载中:占位保持高度稳定,避免下方内容跳动。
      return const SizedBox(height: 36);
    }
    if (genres == null) {
      return Row(
        children: <Widget>[
          Expanded(
            child: Text(
              loc.core_network_error,
              style: context.musicFlowTypography.metadata.copyWith(
                color: context.musicFlowColors.muted,
              ),
            ),
          ),
          MusicFlowButton.ghost(
            label: loc.widgets_retry,
            onPressed: () => ref.invalidate(genresProvider),
          ),
        ],
      );
    }
    if (genres.isEmpty) {
      return Text(
        loc.style_genre_empty,
        style: context.musicFlowTypography.metadata.copyWith(
          color: context.musicFlowColors.muted,
        ),
      );
    }
    return _chipWrap(<Widget>[
      for (final g in genres)
        _StyleChip(
          key: ValueKey<String>('genre-chip-${g.name}'),
          label: g.name,
          countLabel: loc.style_songs_count('${g.songCount}'),
          selected: _genre == g.name,
          onPressed: () => _selectGenre(g.name),
        ),
    ]);
  }

  Widget _chipWrap(List<Widget> children) {
    return Wrap(
      spacing: context.musicFlowSpacing.xs,
      runSpacing: context.musicFlowSpacing.xs,
      children: children,
    );
  }

  Widget _songList(AppLocalizations loc) {
    return AnimatedBuilder(
      animation: _list,
      builder: (context, _) => WindowedListView<Song>(
        controller: _list,
        placeholderExtent: 72,
        itemExtent: MediaQuery.textScalerOf(context).scale(1) <= 1.0
            ? kMusicFlowSongRowHeight
            : null,
        padding: EdgeInsets.only(
          left: context.musicFlowPageHorizontalPadding,
          right: context.musicFlowPageHorizontalPadding,
          top: context.musicFlowSpacing.xs,
          bottom: context.musicFlowSpacing.xxl +
              context.musicFlowShellBottomObstruction,
        ),
        emptyTitle: loc.library_empty_songs,
        emptyDescription: loc.library_empty_songs_desc,
        itemBuilder: (context, index, item) => _buildRow(index, item!),
      ),
    );
  }

  Widget _buildRow(int index, Song song) {
    final currentSongId = ref.watch(
      playerProvider.select((state) => state.currentSong?.id),
    );
    return KeyedSubtree(
      key: ValueKey<String>('style-song-row-${song.id}'),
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

  /// 被点行所在「已加载连续窗口」→ 起播队列(与歌曲库页同款,零网络等待)。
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
}

/// 流派 chip:名称 + 歌曲数,选中态高亮。
class _StyleChip extends StatelessWidget {
  const _StyleChip({
    super.key,
    required this.label,
    required this.countLabel,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final String countLabel;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final spacing = context.musicFlowSpacing;
    final radii = context.musicFlowRadii;
    return MusicFlowPressable(
      semanticLabel: '$label · $countLabel',
      selected: selected,
      onPressed: onPressed,
      borderRadius: radii.pill,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? colors.accent.withValues(alpha: 0.14)
              : colors.surface,
          borderRadius: radii.pill,
          border: Border.all(
            color: selected ? colors.accent : colors.controlBoundary,
            width: 0.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              label,
              style: context.musicFlowTypography.label.copyWith(
                color: selected ? colors.accent : colors.ink,
              ),
            ),
            SizedBox(width: spacing.xxs),
            Text(
              countLabel,
              style: context.musicFlowTypography.metadata.copyWith(
                color: colors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
