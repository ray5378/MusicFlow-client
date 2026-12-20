import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/features/discover/discover_page_support.dart';
import 'package:musicflow_client/features/discover/widgets/discover_playlist_widgets.dart';
import 'package:musicflow_client/features/library/pages/playlist_detail_page.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/library/style_provider.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';

/// 漫游动态歌单 id(`pl-kw-xxxxxxxxxx`)→ 关键词 id(`kw-xxxxxxxxxx`)。
///
/// 后端约定动态歌单 id = `pl-` + 关键词 id(`roamPlaylistIdFor`),故剥掉 `pl-`
/// 前缀即可还原;对已经是关键词 id 的入参原样返回。
String keywordIdFromRoamPlaylistId(String id) =>
    id.startsWith('pl-') ? id.substring(3) : id;

/// 打开关键词详情页(首页关键词卡等入口共用)。
void openKeywordDetailPage(
  BuildContext context, {
  required String roamPlaylistId,
  required String name,
  int? playlistCount,
  String? coverArt,
}) {
  Navigator.of(context).push<void>(
    MusicFlowPageRoute<void>(
      context: context,
      builder: (context) => KeywordDetailPage(
        keywordId: keywordIdFromRoamPlaylistId(roamPlaylistId),
        initialName: name,
        initialPlaylistCount: playlistCount,
        initialCoverArt: coverArt,
      ),
    ),
  );
}

/// 关键词详情页:页头「随机漫游」+ 命中歌单卡片网格。
///
/// - 只显示歌单(封面、标题、歌曲数),不显示歌曲;点卡片进入歌单详情,点封面
///   播放按钮整单播放;
/// - 「随机漫游」逐次拉取当日动态歌单全量歌曲 → 洗牌 → 播放(投屏透传 shuffle);
/// - 歌单分页:首屏一页,底部「加载更多」按页追加(逐页缓存)。
class KeywordDetailPage extends ConsumerStatefulWidget {
  const KeywordDetailPage({
    super.key,
    required this.keywordId,
    required this.initialName,
    this.initialPlaylistCount,
    this.initialCoverArt,
  });

  final String keywordId;
  final String initialName;
  final int? initialPlaylistCount;
  final String? initialCoverArt;

  @override
  ConsumerState<KeywordDetailPage> createState() => _KeywordDetailPageState();
}

class _KeywordDetailPageState extends ConsumerState<KeywordDetailPage> {
  static const int _pageSize = 25;
  int _pages = 1;
  bool _roaming = false;

  KeywordPlaylistsQuery _query(int page) =>
      (id: widget.keywordId, page: page, pageSize: _pageSize);

  Future<void> _startRoam({
    required String roamPlaylistId,
    required String name,
    String? coverArt,
  }) async {
    if (_roaming) return;
    final loc = AppLocalizations.of(context);
    setState(() => _roaming = true);
    try {
      final ok = await playKeywordRoam(
        ref,
        roamPlaylistId,
        coverArtId: coverArt,
        playlistName: name,
      );
      if (!mounted) return;
      if (ok) {
        showMusicFlowToast(context, loc.style_roam_started(name));
      }
    } finally {
      if (mounted) setState(() => _roaming = false);
    }
  }

  void _openPlaylist(KeywordPlaylistItem pl) {
    Navigator.of(context).push<void>(
      MusicFlowPageRoute<void>(
        context: context,
        builder: (context) => PlaylistDetailPage(
          playlistId: pl.id,
          initialName: pl.name,
          initialSongCount: pl.songCount,
          initialCoverArt: pl.coverArt,
        ),
      ),
    );
  }

  void _retry() {
    for (var p = 1; p <= _pages; p++) {
      ref.invalidate(keywordPlaylistsProvider(_query(p)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    // 逐页 watch(1.._pages),把已加载页拼成累计列表。
    final pages = <AsyncValue<KeywordPlaylistsPage>>[
      for (var p = 1; p <= _pages; p++)
        ref.watch(keywordPlaylistsProvider(_query(p))),
    ];
    final first = pages.first;
    final meta = first.valueOrNull?.keyword;
    final name = meta?.name ?? widget.initialName;
    final coverArt = meta?.coverArt ?? widget.initialCoverArt;
    final total =
        first.valueOrNull?.total ?? widget.initialPlaylistCount ?? 0;
    final roamId = (meta != null && meta.roamPlaylistId.isNotEmpty)
        ? meta.roamPlaylistId
        : (widget.keywordId.isEmpty ? '' : 'pl-${widget.keywordId}');
    final items = <KeywordPlaylistItem>[
      for (final page in pages) ...?page.valueOrNull?.items,
    ];
    final canRoam = !_roaming && roamId.isNotEmpty;

    return MusicFlowScaffold(
      topBar: MusicFlowTopBar.back(
        context: context,
        title: name,
        subtitle: loc.style_keyword_playlists_count('$total'),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.fromLTRB(
              context.musicFlowPageHorizontalPadding,
              context.musicFlowSpacing.sm,
              context.musicFlowPageHorizontalPadding,
              context.musicFlowSpacing.xs,
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    loc.style_keyword_playlists_count('$total'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.musicFlowTypography.metadata.copyWith(
                      color: context.musicFlowColors.muted,
                    ),
                  ),
                ),
                SizedBox(width: context.musicFlowSpacing.sm),
                MusicFlowButton.primary(
                  label: loc.style_random_roam,
                  leadingIcon: AppIcons.shuffle,
                  onPressed: canRoam
                      ? () => unawaited(
                            _startRoam(
                              roamPlaylistId: roamId,
                              name: name,
                              coverArt: coverArt,
                            ),
                          )
                      : null,
                ),
              ],
            ),
          ),
          Expanded(
            child: _body(
              loc: loc,
              first: first,
              items: items,
              total: total,
            ),
          ),
        ],
      ),
    );
  }

  Widget _body({
    required AppLocalizations loc,
    required AsyncValue<KeywordPlaylistsPage> first,
    required List<KeywordPlaylistItem> items,
    required int total,
  }) {
    if (first.isLoading && items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (first.hasError && items.isEmpty) {
      return MusicFlowEmptyState(
        icon: AppIcons.cloudOff,
        title: loc.style_playlists_load_failed,
        description: loc.core_network_error,
        actionLabel: loc.widgets_retry,
        onAction: _retry,
      );
    }
    if (items.isEmpty) {
      return MusicFlowEmptyState(
        icon: AppIcons.playlist,
        title: loc.style_keyword_empty,
        description: loc.style_pick_hint,
      );
    }
    final queueOrigin = ref.watch(queueOriginProvider);
    final isPlaying = (queueOrigin?.isPlaylist ?? false)
        ? ref.watch(effectiveIsPlayingProvider)
        : false;
    final hasMore = items.length < total;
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
          itemCount: items.length + (hasMore ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= items.length) {
              return Center(
                child: MusicFlowButton.secondary(
                  label: loc.style_load_more,
                  onPressed: () => setState(() => _pages++),
                ),
              );
            }
            final pl = items[index];
            return DiscoverPlaylistCard(
              width: tileWidth,
              title: pl.name,
              subtitle: loc.discover_track_count('${pl.songCount}'),
              coverArtId: pl.coverArt,
              isNowPlaying: queueOrigin?.matchesPlaylist(pl.id) ?? false,
              isPlaying: isPlaying,
              onTogglePlayback: () => toggleEffectivePlayback(ref),
              onPlay: () => unawaited(
                playLocalPlaylistById(
                  ref,
                  pl.id,
                  coverArtId: pl.coverArt,
                  playlistName: pl.name,
                ),
              ),
              onPressed: () => _openPlaylist(pl),
            );
          },
        );
      },
    );
  }
}
