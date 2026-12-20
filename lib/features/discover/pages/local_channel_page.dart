import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/data/models/playlist.dart';
import 'package:musicflow_client/data/models/recommend.dart';
import 'package:musicflow_client/features/discover/discover_page_support.dart';
import 'package:musicflow_client/features/discover/widgets/discover_playlist_widgets.dart';
import 'package:musicflow_client/features/library/pages/keyword_detail_page.dart';
import 'package:musicflow_client/features/library/pages/playlist_detail_page.dart';
import 'package:musicflow_client/features/library/widgets/playlist_options_sheet.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/library/recommend_provider.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';

/// 频道全部歌单页:首页平台推荐分区的频道标题点击进入,展示该频道的**全部**歌单
/// (服务端 `/v1/local-recommend/channel` 传 full 维度,不受首页 homeCount 截断):
/// - 类合歌单频道 → 全部类合歌单;
/// - 榜单频道 → 该榜单插件已入库的全部榜单;
/// - 本地随机频道 → 该平台全部本地歌单。
///
/// 页面样式与类合歌单详情页一致:卡片网格,点封面播放、点卡片进歌单/类合歌单详情。
class LocalChannelPage extends ConsumerStatefulWidget {
  const LocalChannelPage({super.key, required this.channel});

  final LocalRecommendChannel channel;

  @override
  ConsumerState<LocalChannelPage> createState() => _LocalChannelPageState();
}

class _LocalChannelPageState extends ConsumerState<LocalChannelPage> {
  LocalChannelQuery get _query => (
        pluginId: effectiveChannelPluginId(widget.channel),
        source: widget.channel.source,
      );

  void _retry() => ref.invalidate(localChannelProvider(_query));

  void _openPlaylist(LocalRecommendPlaylist pl) {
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

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final asyncChannel = ref.watch(localChannelProvider(_query));
    final loadFailed = ref.watch(localChannelLoadFailedProvider);
    final loaded = asyncChannel.valueOrNull;
    final channel = loaded ?? widget.channel;
    final items = loaded?.playlists ?? const <LocalRecommendPlaylist>[];
    final title = localChannelTitle(loc, channel);

    return MusicFlowScaffold(
      topBar: MusicFlowTopBar.back(
        context: context,
        title: title,
        subtitle: loaded == null
            ? null
            : loc.style_keyword_playlists_count('${items.length}'),
      ),
      body: _body(
        loc: loc,
        asyncChannel: asyncChannel,
        loaded: loaded,
        channel: channel,
        items: items,
        loadFailed: loadFailed,
      ),
    );
  }

  Widget _body({
    required AppLocalizations loc,
    required AsyncValue<LocalRecommendChannel> asyncChannel,
    required LocalRecommendChannel? loaded,
    required LocalRecommendChannel channel,
    required List<LocalRecommendPlaylist> items,
    required bool loadFailed,
  }) {
    if (loaded == null) {
      if (loadFailed) return _errorState(loc);
      return const Center(child: CircularProgressIndicator());
    }
    if (items.isEmpty) {
      if (loadFailed) return _errorState(loc);
      return MusicFlowEmptyState(
        icon: AppIcons.playlist,
        title: loc.discover_channel_empty,
        description: loc.discover_channel_empty_desc,
      );
    }
    final keywordChannel =
        channel.source == 'keyword' || channel.pluginId == 'keyword-roam';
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
          itemCount: items.length,
          itemBuilder: (context, index) {
            final pl = items[index];
            final isKeyword = pl.kind == 'keyword' || keywordChannel;
            final subtitle = isKeyword && pl.playlistCount != null
                ? '${loc.style_keyword_playlists_count('${pl.playlistCount}')} · ${loc.style_songs_count('${pl.songCount}')}'
                : loc.discover_track_count('${pl.songCount}');
            return DiscoverPlaylistCard(
              width: tileWidth,
              title: pl.name,
              subtitle: subtitle,
              coverArtId: pl.coverArt,
              alwaysFresh: isKeyword,
              isNowPlaying: queueOrigin?.matchesPlaylist(pl.id) ?? false,
              isPlaying: isPlaying,
              onTogglePlayback: () => toggleEffectivePlayback(ref),
              onLongPress: isKeyword
                  ? null
                  : () => showPlaylistOptionsSheet(
                        context: context,
                        playlist: Playlist(
                          id: pl.id,
                          name: pl.name,
                          songCount: pl.songCount,
                          coverArt: pl.coverArt,
                          duration: 0,
                        ),
                      ),
              onPlay: isKeyword
                  ? () => playKeywordRoam(
                        ref,
                        pl.id,
                        coverArtId: pl.coverArt,
                        playlistName: pl.name,
                      )
                  : () => playLocalPlaylistById(
                        ref,
                        pl.id,
                        coverArtId: pl.coverArt,
                        playlistName: pl.name,
                      ),
              onPressed: isKeyword
                  ? () => openKeywordDetailPage(
                        context,
                        roamPlaylistId: pl.id,
                        name: pl.name,
                        playlistCount: pl.playlistCount ?? pl.songCount,
                        coverArt: pl.coverArt,
                      )
                  : () => _openPlaylist(pl),
            );
          },
        );
      },
    );
  }

  Widget _errorState(AppLocalizations loc) {
    return MusicFlowEmptyState(
      icon: AppIcons.cloudOff,
      title: loc.style_playlists_load_failed,
      description: loc.core_network_error,
      actionLabel: loc.widgets_retry,
      onAction: _retry,
    );
  }
}
