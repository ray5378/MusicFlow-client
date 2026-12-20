import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/data/models/playlist.dart';
import 'package:musicflow_client/data/models/recommend.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/library/recommend_provider.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';
import 'package:musicflow_client/features/discover/discover_page_support.dart';
import 'package:musicflow_client/features/discover/widgets/discover_playlist_widgets.dart';
import 'package:musicflow_client/features/discover/widgets/discover_section_message.dart';
import 'package:musicflow_client/features/discover/pages/local_channel_page.dart';
import 'package:musicflow_client/features/discover/widgets/hoverable_horizontal_scroll.dart';
import 'package:musicflow_client/features/library/pages/keyword_detail_page.dart';
import 'package:musicflow_client/features/library/pages/playlist_detail_page.dart';
import 'package:musicflow_client/features/library/widgets/playlist_options_sheet.dart';

export 'package:musicflow_client/features/discover/discover_page_support.dart'
    show localChannelTitle, effectiveChannelPluginId;

/// 平台推荐(按平台,原「本地随机」):由后端 /v1/local-recommend 提供,
/// 从本地库按平台随机挑歌单。歌单均已入库,点击直接打开本地歌单,无需导入刷新。
///
/// 从 `discover_page.dart` 抽出（v5.8.4 大页面拆分子组件，行为零变更）。
class LocalPlatformRecommendSection extends ConsumerWidget {
  const LocalPlatformRecommendSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = AppLocalizations.of(context);
    final channelsAsync = ref.watch(localRecommendChannelsProvider);
    final loadFailed = ref.watch(localRecommendChannelsLoadFailedProvider);
    // 当前播放来源：识别正在播放的歌单（封面叠加跳动竖条）。
    final queueOrigin = ref.watch(queueOriginProvider);
    // 仅在播放来源是歌单时才订阅有效播放态（避免无谓唤醒投屏/直投 provider）。
    final isPlaying = (queueOrigin?.isPlaylist ?? false)
        ? ref.watch(effectiveIsPlayingProvider)
        : false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        MusicFlowSectionHeader.compact(title: loc.discover_local_random),
        SizedBox(height: context.musicFlowSpacing.xxs),
        channelsAsync.when(
          skipLoadingOnRefresh: true,
          skipLoadingOnReload: true,
          data: (channels) {
            final allPlaylists = channels.expand((c) => c.playlists).toList();
            if (allPlaylists.isEmpty) {
              // 数据驱动解耦:服务端暂无平台推荐数据时整块隐藏;仅加载失败才保留
              // 错误提示(可重试),避免空数据/失败占位堆满首屏。
              if (!loadFailed) return const SizedBox.shrink();
              return DiscoverSectionMessage(
                title: loc.discover_unavailable_local_random,
                description: loc.discover_error_desc_check_route,
                icon: AppIcons.cloudOff,
                onRetry: () => ref.invalidate(localRecommendChannelsProvider),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (final channel in channels)
                  if (channel.playlists.isNotEmpty) ...<Widget>[
                    if (channels.length > 1)
                      SizedBox(height: context.musicFlowSpacing.sm),
                    // 频道标题:可点击快捷方式 → 该频道全部歌单独立页(样式同类合歌单页)。
                    MusicFlowPressable(
                      key: ValueKey<String>(
                        'local-channel-title-${channel.source}-${channel.pluginId}',
                      ),
                      semanticLabel: localChannelTitle(loc, channel),
                      onPressed: () => _openChannel(context, channel),
                      borderRadius: context.musicFlowRadii.control,
                      minimumSize: const Size(0, 0),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                localChannelTitle(loc, channel),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.musicFlowTypography.label.copyWith(
                                  color: context.musicFlowColors.accent,
                                ),
                              ),
                            ),
                            SizedBox(width: context.musicFlowSpacing.xxs),
                            Icon(
                              AppIcons.chevronRight,
                              size: 16,
                              color: context.musicFlowColors.accent,
                            ),
                          ],
                        ),
                      ),
                    ),
                    // 有说明性 tagline 时作为副标题展示(缺省不显示)。
                    if (channel.tagline case final tagline?
                        when tagline.isNotEmpty) ...[
                      SizedBox(height: context.musicFlowSpacing.xxs),
                      Text(
                        tagline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.musicFlowTypography.metadata,
                      ),
                    ],
                    SizedBox(height: context.musicFlowSpacing.xxs),
                    HoverableHorizontalScroll(
                      builder: (context, controller) => SizedBox(
                        height: playlistRailHeight(context),
                        child: ListView.separated(
                          clipBehavior: Clip.none,
                          controller: controller,
                          scrollDirection: Axis.horizontal,
                          // 严格视口渲染：只为视口内的封面构建/加载，不为视口外预热。
                          cacheExtent: 0,
                          padding: EdgeInsets.zero,
                          itemCount: channel.playlists.length,
                          separatorBuilder: (context, index) =>
                              SizedBox(width: context.musicFlowSpacing.sm),
                          itemBuilder: (context, index) {
                            final pl = channel.playlists[index];
                            // 关键词漫游卡(kind=='keyword',动态漫游歌单):
                            // 点播放 = 洗牌漫游,点卡片 = 进关键词命中歌单列表。
                            final isKeyword =
                                pl.kind == 'keyword' ||
                                channel.source == 'keyword';
                            if (isKeyword) {
                              return DiscoverPlaylistCard(
                                width: kPlaylistCardWidth,
                                title: pl.name,
                                subtitle: loc.discover_track_count(
                                  '${pl.songCount}',
                                ),
                                coverArtId: pl.coverArt,
                                alwaysFresh: true,
                                isNowPlaying:
                                    queueOrigin?.matchesPlaylist(pl.id) ??
                                    false,
                                isPlaying: isPlaying,
                                onTogglePlayback: () =>
                                    toggleEffectivePlayback(ref),
                                onPlay: () => playKeywordRoam(
                                  ref,
                                  pl.id,
                                  coverArtId: pl.coverArt,
                                  playlistName: pl.name,
                                ),
                                onPressed: () => openKeywordDetailPage(
                                  context,
                                  roamPlaylistId: pl.id,
                                  name: pl.name,
                                  playlistCount: pl.songCount,
                                  coverArt: pl.coverArt,
                                ),
                              );
                            }
                            return DiscoverPlaylistCard(
                              width: kPlaylistCardWidth,
                              title: pl.name,
                              subtitle: loc.discover_track_count(
                                '${pl.songCount}',
                              ),
                              coverArtId: pl.coverArt,
                              isNowPlaying:
                                  queueOrigin?.matchesPlaylist(pl.id) ?? false,
                              isPlaying: isPlaying,
                              onTogglePlayback: () =>
                                  toggleEffectivePlayback(ref),
                              onLongPress: () => showPlaylistOptionsSheet(
                                context: context,
                                playlist: Playlist(
                                  id: pl.id,
                                  name: pl.name,
                                  songCount: pl.songCount,
                                  coverArt: pl.coverArt,
                                  duration: 0,
                                ),
                              ),
                              onPlay: () => playLocalPlaylistById(
                                ref,
                                pl.id,
                                coverArtId: pl.coverArt,
                                playlistName: pl.name,
                              ),
                              onPressed: () {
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
                              },
                            );
                          },
                        ),
                      ),
                    ),
                  ],
              ],
            );
          },
          loading: () => SizedBox(
            height: playlistRailHeight(context),
            child: ListView.separated(
              clipBehavior: Clip.none,
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              itemCount: 4,
              separatorBuilder: (context, index) =>
                  SizedBox(width: context.musicFlowSpacing.sm),
              itemBuilder: (context, index) =>
                  DiscoverPlaylistCardLoading(width: kPlaylistCardWidth),
            ),
          ),
          error: (error, stackTrace) => DiscoverSectionMessage(
            title: loc.discover_local_random_load_failed,
            description: loc.discover_error_desc_switch_route,
            icon: AppIcons.cloudOff,
            onRetry: () => ref.invalidate(localRecommendChannelsProvider),
          ),
        ),
      ],
    );
  }

  /// 打开频道全部歌单页(点击频道标题)。
  void _openChannel(BuildContext context, LocalRecommendChannel channel) {
    Navigator.of(context).push<void>(
      MusicFlowPageRoute<void>(
        context: context,
        builder: (context) => LocalChannelPage(channel: channel),
      ),
    );
  }
}
