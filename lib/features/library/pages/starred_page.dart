import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/data/models/playlist.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/api/music_provider.dart';
import 'package:musicflow_client/providers/ui/navigation_provider.dart';
import 'package:musicflow_client/providers/library/playlist_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';
import 'package:musicflow_client/widgets/cover_art_image.dart';
import 'package:musicflow_client/widgets/visible_remote_retry_scope.dart';
import 'package:musicflow_client/features/discover/widgets/discover_media_widgets.dart';
import 'package:musicflow_client/features/player/widgets/song_options_sheet.dart';
import 'package:musicflow_client/features/library/widgets/album_options_sheet.dart';
import 'package:musicflow_client/features/library/widgets/artist_options_sheet.dart';
import 'package:musicflow_client/features/library/widgets/library_collection_components.dart';
import 'package:musicflow_client/features/library/widgets/play_all_toggle.dart';
import 'package:musicflow_client/features/library/widgets/playlist_options_sheet.dart';
import 'package:musicflow_client/features/library/pages/album_detail_page.dart';
import 'package:musicflow_client/features/library/pages/artist_detail_page.dart';
import 'package:musicflow_client/features/library/pages/playlist_detail_page.dart';

enum StarredTab { playlists, songs, albums, artists }

/// 收藏歌曲页播放队列的来源标识（用于「播放全部」按钮切换暂停/继续）。
const _starredSongsOriginId = 'collection:starred-songs';

class StarredPage extends ConsumerWidget {
  const StarredPage({super.key, this.initialTab = StarredTab.playlists});

  final StarredTab initialTab;

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(starredProvider);
    ref.invalidate(favoritePlaylistsProvider);
    await ref.read(starredProvider.future);
    await ref.read(favoritePlaylistsProvider.future);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = AppLocalizations.of(context);
    final starredAsync = ref.watch(starredProvider);
    final playlistsAsync = ref.watch(favoritePlaylistsProvider);
    final loadFailed = ref.watch(starredLoadFailedProvider);
    final playlistsLoadFailed = ref.watch(favoritePlaylistsLoadFailedProvider);
    final value = starredAsync.valueOrNull;
    final playlists = playlistsAsync.valueOrNull;
    final playlistsCount = playlistsLoadFailed ? null : playlists?.length;
    final countsReady = value != null && !loadFailed;
    // 各分区数量来自服务端总数（歌曲/专辑/歌手取 getStarred2 的 *Total，
    // 歌单取分页接口 total 对应的完整收藏歌单数），与 Web 收藏页一致。
    final tabCounts = <int?>[
      playlistsCount,
      countsReady ? value.songTotal : null,
      countsReady ? value.albumTotal : null,
      countsReady ? value.artistTotal : null,
    ];
    final total = !countsReady
        ? null
        : value.songTotal +
              value.albumTotal +
              value.artistTotal +
              (playlistsCount ?? 0);
    // 标题下方只显示收藏总数。
    final subtitleText = total == null
        ? null
        : loc.library_starred_total('$total');

    return VisibleRemoteRetryScope(
      branchIndex: libraryBranchIndex,
      debugLabel: 'starred_page',
      shouldRetry: (ref) =>
          loadFailed || playlistsLoadFailed || starredAsync.hasError,
      onRetry: (ref) {
        ref.invalidate(starredProvider);
        ref.invalidate(favoritePlaylistsProvider);
      },
      child: DefaultTabController(
        length: StarredTab.values.length,
        initialIndex: initialTab.index,
        child: Builder(
          builder: (tabContext) {
            final controller = DefaultTabController.of(tabContext);
            return MusicFlowScaffold(
              topBar: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  MusicFlowTopBar.back(
                    context: tabContext,
                    title: loc.library_starred_title,
                    subtitle: subtitleText,
                  ),
                  _StarredTabStrip(controller: controller, counts: tabCounts),
                  const MusicFlowDivider(),
                ],
              ),
              body: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1400),
                  child: TabBarView(
                    controller: controller,
                    children: <Widget>[
                      _buildPlaylistsTab(context, ref),
                      _buildSongsTab(context, ref),
                      _buildAlbumsTab(context, ref),
                      _buildArtistsTab(context, ref),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildPlaylistsTab(BuildContext context, WidgetRef ref) {
    final loc = AppLocalizations.of(context);
    final playlistsAsync = ref.watch(favoritePlaylistsProvider);
    final loadFailed = ref.watch(favoritePlaylistsLoadFailedProvider);

    return playlistsAsync.when(
      data: (playlists) {
        if (loadFailed && playlists.isEmpty) {
          return MusicFlowErrorState(
            title: loc.library_starred_playlists_load_failed,
            description: loc.library_starred_load_failed_desc,
            actionLabel: loc.widgets_retry,
            onAction: () => ref.invalidate(favoritePlaylistsProvider),
          );
        }
        if (playlists.isEmpty) {
          return _refreshableEmpty(
            context: context,
            ref: ref,
            title: loc.library_starred_no_playlists,
            description: loc.library_starred_no_playlists_desc,
            icon: AppIcons.playlist,
          );
        }

        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final largeText = textScale >= 1.6;
        final content = largeText
            ? ListView.builder(
                key: const ValueKey<String>('starred-playlists-list-scroll'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(
                  bottom:
                      context.musicFlowSpacing.xxl +
                      context.musicFlowShellBottomObstruction,
                ),
                itemCount: playlists.length,
                itemBuilder: (context, index) {
                  final pl = playlists[index];
                  return DiscoverPlaylistTile(
                    playlist: pl,
                    onPressed: () => _openPlaylist(context, ref, pl.id),
                    onLongPress: () => showPlaylistOptionsSheet(
                      context: context,
                      playlist: pl,
                    ),
                  );
                },
              )
            : GridView.builder(
                key: const ValueKey<String>('starred-playlists-grid-scroll'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  context.musicFlowPageHorizontalPadding,
                  context.musicFlowSpacing.md,
                  context.musicFlowPageHorizontalPadding,
                  context.musicFlowSpacing.xxl +
                      context.musicFlowShellBottomObstruction,
                ),
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 200,
                  // 卡片(封面 + 信息条) + 悬停浮起/底部阴影净空。
                  mainAxisExtent: 282 + 48 * (textScale - 1).clamp(0.0, 1.5),
                  crossAxisSpacing: context.musicFlowSpacing.sm,
                  mainAxisSpacing: context.musicFlowSpacing.md,
                ),
                itemCount: playlists.length,
                itemBuilder: (context, index) {
                  final pl = playlists[index];
                  return _StarredPlaylistTile(
                    playlist: pl,
                    onPressed: () => _openPlaylist(context, ref, pl.id),
                    onLongPress: () => showPlaylistOptionsSheet(
                      context: context,
                      playlist: pl,
                    ),
                  );
                },
              );

        return MusicFlowRefreshView(
          onRefresh: () => _refresh(ref),
          child: content,
        );
      },
      loading: () => const MusicFlowAlbumGridSkeleton(count: 6),
      error: (error, stackTrace) => MusicFlowErrorState(
        title: loc.library_starred_playlists_load_failed,
        description: loc.library_starred_load_failed_desc,
        actionLabel: loc.widgets_retry,
        onAction: () => ref.invalidate(favoritePlaylistsProvider),
      ),
    );
  }

  void _openPlaylist(BuildContext context, WidgetRef ref, String playlistId) {
    final pl = ref
        .read(favoritePlaylistsProvider)
        .valueOrNull
        ?.where((p) => p.id == playlistId)
        .firstOrNull;
    Navigator.of(context).push<void>(
      MusicFlowPageRoute<void>(
        context: context,
        builder: (context) => PlaylistDetailPage(
          playlistId: playlistId,
          initialName: pl?.name,
          initialSongCount: pl?.songCount,
          initialCoverArt: pl?.coverArt,
        ),
      ),
    );
  }

  Widget _buildSongsTab(BuildContext context, WidgetRef ref) {
    final loc = AppLocalizations.of(context);
    final queueOrigin = ref.watch(queueOriginProvider);
    final isNowPlaying =
        queueOrigin?.matchesCollectionId(_starredSongsOriginId) ?? false;
    final isPlaying = isNowPlaying
        ? ref.watch(effectiveIsPlayingProvider)
        : false;
    final starredAsync = ref.watch(starredProvider);
    return starredAsync.when(
      data: (starred) {
        final songs = starred.songs;
        if (songs.isEmpty) {
          return _refreshableEmpty(
            context: context,
            ref: ref,
            title: loc.library_starred_no_songs,
            description: loc.library_starred_no_songs_desc,
            icon: AppIcons.heartOutline,
          );
        }

        final playToggle = resolvePlayAllToggle(
          loc: loc,
          isNowPlaying: isNowPlaying,
          isPlaying: isPlaying,
          onPlay: () => playEffectiveQueue(
            ref,
            songs,
            origin: const QueueOrigin(
              QueueOriginKind.other,
              _starredSongsOriginId,
            ),
          ),
          onTogglePlayback: () => toggleEffectivePlayback(ref),
        );

        return MusicFlowRefreshView(
          onRefresh: () => _refresh(ref),
          child: ListView.builder(
            key: const ValueKey<String>('starred-songs-scroll'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(
              bottom:
                  context.musicFlowSpacing.xxl +
                  context.musicFlowShellBottomObstruction,
            ),
            itemCount: songs.length + 1,
            itemBuilder: (context, listIndex) {
              if (listIndex == 0) {
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    context.musicFlowPageHorizontalPadding,
                    context.musicFlowSpacing.sm,
                    context.musicFlowPageHorizontalPadding,
                    context.musicFlowSpacing.xs,
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: context.musicFlowSpacing.sm,
                    runSpacing: context.musicFlowSpacing.xs,
                    children: <Widget>[
                      Text(
                        loc.library_songs_count('${songs.length}'),
                        style: context.musicFlowTypography.headline,
                      ),
                      MusicFlowButton.ghost(
                        label: playToggle.label,
                        leadingIcon: playToggle.icon,
                        onPressed: playToggle.onPressed,
                      ),
                    ],
                  ),
                );
              }

              final index = listIndex - 1;
              final song = songs[index];
              // 当前播放歌曲 id：识别正在播放的歌曲行（封面叠加跳动竖条）。
              final currentSongId = ref.watch(
                playerProvider.select((state) => state.currentSong?.id),
              );
              return SongListItem(
                song: song,
                index: index,
                variant: SongListItemVariant.standard,
                isCurrent: song.id == currentSongId,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: context.musicFlowPageHorizontalPadding,
                  vertical: context.musicFlowSpacing.xs,
                ),
                onTap: () => playEffectiveQueue(
                  ref,
                  songs,
                  startIndex: index,
                  origin: const QueueOrigin(
                    QueueOriginKind.other,
                    _starredSongsOriginId,
                  ),
                ),
                onLongPress: () =>
                    showSongOptionsSheet(context: context, song: song),
              );
            },
          ),
        );
      },
      loading: () => const MusicFlowMediaListSkeleton(count: 7),
      error: (error, stackTrace) => MusicFlowErrorState(
        title: loc.library_starred_load_failed,
        description: loc.library_starred_load_failed_desc,
        actionLabel: loc.widgets_retry,
        onAction: () => ref.invalidate(starredProvider),
      ),
    );
  }

  Widget _buildAlbumsTab(BuildContext context, WidgetRef ref) {
    final loc = AppLocalizations.of(context);
    final starredAsync = ref.watch(starredProvider);
    return starredAsync.when(
      data: (starred) {
        final albums = starred.albums;
        if (albums.isEmpty) {
          return _refreshableEmpty(
            context: context,
            ref: ref,
            title: loc.library_starred_no_albums,
            description: loc.library_starred_no_albums_desc,
            icon: AppIcons.albumOutline,
          );
        }

        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final largeText = textScale >= 1.6;
        final content = largeText
            ? ListView.builder(
                key: const ValueKey<String>('starred-albums-list-scroll'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(
                  bottom:
                      context.musicFlowSpacing.xxl +
                      context.musicFlowShellBottomObstruction,
                ),
                itemCount: albums.length,
                itemBuilder: (context, index) {
                  final album = albums[index];
                  return MusicFlowAlbumRow(
                    album: album,
                    onPressed: () => _openAlbum(context, album.id),
                    onLongPress: () => showAlbumOptionsSheet(
                      context: context,
                      ref: ref,
                      album: album,
                    ),
                  );
                },
              )
            : GridView.builder(
                key: const ValueKey<String>('starred-albums-grid-scroll'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  context.musicFlowPageHorizontalPadding,
                  context.musicFlowSpacing.md,
                  context.musicFlowPageHorizontalPadding,
                  context.musicFlowSpacing.xxl +
                      context.musicFlowShellBottomObstruction,
                ),
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 200,
                  // 卡片(封面 + 信息区) + 悬停浮起/底部阴影净空。
                  mainAxisExtent: 298 + 52 * (textScale - 1).clamp(0.0, 1.5),
                  crossAxisSpacing: context.musicFlowSpacing.sm,
                  mainAxisSpacing: context.musicFlowSpacing.md,
                ),
                itemCount: albums.length,
                itemBuilder: (context, index) {
                  final album = albums[index];
                  return MusicFlowAlbumTile(
                    album: album,
                    onPressed: () => _openAlbum(context, album.id),
                    onLongPress: () => showAlbumOptionsSheet(
                      context: context,
                      ref: ref,
                      album: album,
                    ),
                  );
                },
              );

        return MusicFlowRefreshView(
          onRefresh: () => _refresh(ref),
          child: content,
        );
      },
      loading: () => const MusicFlowAlbumGridSkeleton(count: 6),
      error: (error, stackTrace) => MusicFlowErrorState(
        title: loc.library_starred_load_failed,
        description: loc.library_starred_load_failed_desc,
        actionLabel: loc.widgets_retry,
        onAction: () => ref.invalidate(starredProvider),
      ),
    );
  }

  Widget _buildArtistsTab(BuildContext context, WidgetRef ref) {
    final loc = AppLocalizations.of(context);
    final starredAsync = ref.watch(starredProvider);
    return starredAsync.when(
      data: (starred) {
        final artists = starred.artists;
        if (artists.isEmpty) {
          return _refreshableEmpty(
            context: context,
            ref: ref,
            title: loc.library_starred_no_artists,
            description: loc.library_starred_no_artists_desc,
            icon: AppIcons.profile,
          );
        }

        final textScale = MediaQuery.textScalerOf(context).scale(1);
        return MusicFlowRefreshView(
          onRefresh: () => _refresh(ref),
          // 与艺术家库（ArtistListPage）一致的整卡网格：圆形头像 + 名称 + 专辑数，
          // 不再用横排列表行。
          child: GridView.builder(
            key: const ValueKey<String>('starred-artists-scroll'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              context.musicFlowPageHorizontalPadding,
              context.musicFlowSpacing.md,
              context.musicFlowPageHorizontalPadding,
              context.musicFlowSpacing.xxl +
                  context.musicFlowShellBottomObstruction,
            ),
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 190,
              mainAxisExtent: 224 + (textScale - 1).clamp(0.0, 1.5) * 48,
              mainAxisSpacing: context.musicFlowSpacing.sm,
              crossAxisSpacing: context.musicFlowSpacing.sm,
            ),
            itemCount: artists.length,
            itemBuilder: (context, index) {
              final artist = artists[index];
              return MusicFlowArtistTile(
                key: ValueKey('starred-artist-${artist.id}'),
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
              );
            },
          ),
        );
      },
      loading: () => const MusicFlowMediaListSkeleton(count: 5),
      error: (error, stackTrace) => MusicFlowErrorState(
        title: loc.library_starred_load_failed,
        description: loc.library_starred_load_failed_desc,
        actionLabel: loc.widgets_retry,
        onAction: () => ref.invalidate(starredProvider),
      ),
    );
  }

  Widget _refreshableEmpty({
    required BuildContext context,
    required WidgetRef ref,
    required String title,
    required String description,
    required IconData icon,
  }) {
    return MusicFlowRefreshView(
      onRefresh: () => _refresh(ref),
      child: CustomScrollView(
        key: const ValueKey<String>('starred-empty-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: <Widget>[
          SliverPadding(
            padding: EdgeInsets.only(
              bottom: context.musicFlowShellBottomObstruction,
            ),
            sliver: SliverFillRemaining(
              hasScrollBody: false,
              child: MusicFlowEmptyState(
                title: title,
                description: description,
                icon: icon,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openAlbum(BuildContext context, String albumId) {
    Navigator.of(context).push<void>(
      MusicFlowPageRoute<void>(
        context: context,
        builder: (_) => AlbumDetailPage(albumId: albumId),
      ),
    );
  }
}

class _StarredTabStrip extends StatefulWidget {
  const _StarredTabStrip({required this.controller, required this.counts});

  final TabController controller;

  /// 四个分区（歌单/歌曲/专辑/歌手）对应的数量；尚未加载或加载失败时为 null。
  final List<int?> counts;

  @override
  State<_StarredTabStrip> createState() => _StarredTabStripState();
}

class _StarredTabStripState extends State<_StarredTabStrip> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(covariant _StarredTabStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_handleControllerChanged);
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChanged);
    super.dispose();
  }

  void _handleControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final labels = <String>[
      loc.library_playlists,
      loc.library_songs,
      loc.library_albums,
      loc.library_artists,
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(
        context.musicFlowPageHorizontalPadding,
        0,
        context.musicFlowPageHorizontalPadding,
        context.musicFlowSpacing.sm,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.musicFlowColors.raised,
          borderRadius: context.musicFlowRadii.control,
        ),
        child: Row(
          children: <Widget>[
            for (var index = 0; index < labels.length; index++)
              Expanded(
                child: _buildTab(
                  context,
                  loc: loc,
                  index: index,
                  label: labels[index],
                  count: index < widget.counts.length
                      ? widget.counts[index]
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTab(
    BuildContext context, {
    required AppLocalizations loc,
    required int index,
    required String label,
    required int? count,
  }) {
    final colors = context.musicFlowColors;
    final selected = widget.controller.index == index;
    final foreground = selected ? colors.accent : colors.muted;
    final semanticLabel = count == null
        ? loc.library_starred_label(label)
        : loc.library_starred_label_with_count(label, '$count');
    return MusicFlowPressable(
      semanticLabel: semanticLabel,
      selected: selected,
      onPressed: () => widget.controller.animateTo(
        index,
        duration: context.musicFlowMotion.resolve(
          context,
          context.musicFlowMotion.state,
        ),
        curve: context.musicFlowMotion.easeOut,
      ),
      minimumSize: Size(
        double.infinity,
        context.musicFlowInteraction.minimumTouchTarget,
      ),
      borderRadius: context.musicFlowRadii.control,
      child: Ink(
        decoration: BoxDecoration(
          color: selected
              ? colors.accent.withValues(alpha: 0.14)
              : Colors.transparent,
          borderRadius: context.musicFlowRadii.control,
        ),
        child: Center(
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.musicFlowSpacing.xs,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    label,
                    style: context.musicFlowTypography.label.copyWith(
                      color: foreground,
                    ),
                  ),
                  if (count != null) ...<Widget>[
                    SizedBox(width: context.musicFlowSpacing.xxs),
                    Text(
                      '$count',
                      key: ValueKey<String>(
                        'starred-tab-count-${StarredTab.values[index].name}',
                      ),
                      style: context.musicFlowTypography.metadata.copyWith(
                        color: foreground,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「我喜欢 - 歌单」分区网格卡片：与 MusicFlowAlbumTile 布局对齐。
class _StarredPlaylistTile extends StatelessWidget {
  const _StarredPlaylistTile({
    required this.playlist,
    required this.onPressed,
    this.onLongPress,
  });

  final Playlist playlist;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final radius = context.musicFlowRadii.control;
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;
    return Align(
      alignment: Alignment.topLeft,
      child: MusicFlowHoverFloat(
        borderRadius: radius,
        baseColor: colors.surface,
        hoverColor: colors.raised,
        baseShadows: musicFlowCardRestShadows(context),
        border: Border.all(color: colors.divider),
        builder: (context, hovered) => MusicFlowPressable(
          semanticLabel: loc.library_starred_playlist_favorited_semantics(
            playlist.name,
            '${playlist.songCount}',
          ),
          pressedOverlayColor: Colors.transparent,
          onPressed: onPressed,
          onLongPress: onLongPress,
          minimumSize: const Size(96, 96),
          borderRadius: radius,
          child: ClipRRect(
            borderRadius: radius,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                AspectRatio(
                  aspectRatio: 1,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      MusicFlowHoverScale(
                        hovered: hovered,
                        child:
                            playlist.coverArt != null &&
                                playlist.coverArt!.isNotEmpty
                            ? CoverArtImage(
                                coverArtId: playlist.coverArt,
                                requestSize: 420,
                                fit: BoxFit.cover,
                                semanticLabel: loc
                                    .library_starred_playlist_cover_semantics(
                                      playlist.name,
                                    ),
                              )
                            : Container(
                                color: colors.surface,
                                child: Center(
                                  child: Icon(
                                    AppIcons.playlist,
                                    size: 40,
                                    color: colors.accent,
                                  ),
                                ),
                              ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: kMusicFlowCoverInfoScrimHeight,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: musicFlowCoverScrimGradient(context),
                            ),
                          ),
                        ),
                      ),
                      PositionedDirectional(
                        start: context.musicFlowSpacing.xs,
                        bottom: context.musicFlowSpacing.xs,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: context.musicFlowRadii.pill,
                            border: Border.all(color: colors.controlBoundary),
                          ),
                          child: Padding(
                            padding: EdgeInsets.all(
                              context.musicFlowSpacing.xxs,
                            ),
                            child: Icon(
                              AppIcons.heart,
                              size: 16,
                              color: colors.error,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: musicFlowCoverInfoGradient(context),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        AnimatedDefaultTextStyle(
                          duration: motion.resolve(
                            context,
                            kMusicFlowHoverTitleDuration,
                          ),
                          curve: motion.easeOut,
                          style: context.musicFlowTypography.title.copyWith(
                            color: hovered ? colors.accent : colors.ink,
                          ),
                          child: Text(
                            playlist.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        SizedBox(height: context.musicFlowSpacing.xxs),
                        Text(
                          loc.library_starred_playlist_meta(
                            '${playlist.songCount}',
                            playlist.durationString,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.musicFlowTypography.metadata.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
