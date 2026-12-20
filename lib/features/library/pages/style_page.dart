import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/data/models/genre.dart';
import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/features/library/pages/keyword_detail_page.dart';
import 'package:musicflow_client/features/library/widgets/windowed_list_view.dart';
import 'package:musicflow_client/features/library/widgets/windowed_paginated_list.dart';
import 'package:musicflow_client/features/player/widgets/song_options_sheet.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/api/music_provider.dart';
import 'package:musicflow_client/providers/library/style_provider.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';

/// 「风格」页:类合歌单 chips(置顶) + 流派 chips 同页展示(对齐 Web `/genres`)。
///
/// - 点流派 → 下方切到该流派歌曲列表(服务端按 genre 过滤 + 窗口化分页);
/// - 点类合歌单 → 进入类合歌单详情页(只显示命中歌单,不含歌曲);
/// - 类合歌单来自内置插件 keyword-roam,插件停用/无条目时整块隐藏。
class StylePage extends ConsumerStatefulWidget {
  const StylePage({super.key});

  @override
  ConsumerState<StylePage> createState() => _StylePageState();
}

class _StylePageState extends ConsumerState<StylePage> {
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
    final keywords = ref.watch(keywordsProvider).valueOrNull ??
        const <KeywordItem>[];
    final maxChipHeight = MediaQuery.sizeOf(context).height * 0.42;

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
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxChipHeight),
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    context.musicFlowPageHorizontalPadding,
                    context.musicFlowSpacing.xs,
                    context.musicFlowPageHorizontalPadding,
                    context.musicFlowSpacing.xs,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      // 类合歌单 chips 放在流派标签之上(与 Web /genres 一致)。
                      if (keywords.isNotEmpty) ...<Widget>[
                        MusicFlowSectionHeader.compact(
                          title: loc.style_keywords_title,
                        ),
                        SizedBox(height: context.musicFlowSpacing.xs),
                        _chipWrap(<Widget>[
                          for (final k in keywords)
                            _StyleChip(
                              key: ValueKey<String>('keyword-chip-${k.id}'),
                              label: k.name,
                              countLabel:
                                  loc.style_keyword_playlists_count(
                                '${k.playlistCount}',
                              ),
                              selected: false,
                              onPressed: () => _openKeyword(k),
                            ),
                        ]),
                        SizedBox(height: context.musicFlowSpacing.md),
                      ],
                      MusicFlowSectionHeader.compact(
                        title: loc.style_genres_title,
                      ),
                      SizedBox(height: context.musicFlowSpacing.xs),
                      _genresSection(
                        loc: loc,
                        genresAsync: genresAsync,
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: _genre == null
                    ? MusicFlowEmptyState(
                        icon: AppIcons.equalizer,
                        title: loc.style_title,
                        description: loc.style_pick_hint,
                      )
                    : _songList(loc),
              ),
            ],
          ),
        ),
      ),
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

/// 风格/关键词 chip:名称 + 计数,选中态高亮。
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
