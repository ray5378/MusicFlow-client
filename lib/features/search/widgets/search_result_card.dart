import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:remixicon/remixicon.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/utils/cover_ref_security.dart';
import 'package:musicflow_client/data/models/search.dart';
import 'package:musicflow_client/data/repositories/search_repository.dart';
import 'package:musicflow_client/widgets/cover_art_image.dart';
import 'package:musicflow_client/features/library/pages/remote_album_page.dart';
import 'package:musicflow_client/features/library/pages/remote_artist_page.dart';
import 'package:musicflow_client/features/library/pages/remote_playlist_page.dart';
import 'package:musicflow_client/features/search/search_actions.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';

/// 远程搜索结果展示:按类目渲染歌曲/专辑/艺术家/歌单卡片,
/// 每个卡片支持「播放」与(适用时)「加入库」。
class SearchResultList extends ConsumerWidget {
  final SearchEntityKind kind;
  final SearchOutcome outcome;

  /// 是否自带底部留白(含 mini 播放条避让)。
  /// 搜索页按「歌单/歌曲/专辑/艺术家」分组堆叠多个结果列表时,只有最后一组
  /// 需要底部留白,其余组传 false 避免叠加出多份空白。
  final bool includeBottomPadding;

  const SearchResultList({
    super.key,
    required this.kind,
    required this.outcome,
    this.includeBottomPadding = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    switch (kind) {
      case SearchEntityKind.song:
        return _songList(context, ref, outcome.songs);
      case SearchEntityKind.album:
        return _cardGrid(
          context,
          ref,
          outcome.albums
              .map(
                (a) => SearchAlbumCard(
                  album: a,
                  onPlay: () => playRemoteSearchCollection(
                    context,
                    ref,
                    SearchEntityKind.album,
                    a.providerId,
                    SearchSongLike(id: a.id, source: a.source),
                  ),
                  onImport: () => importSearchAlbum(context, ref, a),
                  onOpen: () => Navigator.of(context).push<void>(
                    MusicFlowPageRoute<void>(
                      context: context,
                      builder: (_) =>
                          RemoteAlbumPage(album: a, providerId: a.providerId),
                    ),
                  ),
                ),
              )
              .toList(),
        );
      case SearchEntityKind.artist:
        return _cardGrid(
          context,
          ref,
          outcome.artists
              .map(
                (a) => SearchArtistCard(
                  artist: a,
                  onPlay: () => playRemoteSearchCollection(
                    context,
                    ref,
                    SearchEntityKind.artist,
                    a.providerId,
                    SearchSongLike(name: a.name),
                  ),
                  onOpen: () => Navigator.of(context).push<void>(
                    MusicFlowPageRoute<void>(
                      context: context,
                      builder: (_) =>
                          RemoteArtistPage(artist: a, providerId: a.providerId),
                    ),
                  ),
                ),
              )
              .toList(),
        );
      case SearchEntityKind.playlist:
        return _cardGrid(
          context,
          ref,
          outcome.playlists
              .map(
                (p) => SearchPlaylistCard(
                  playlist: p,
                  onPlay: () => playRemoteSearchCollection(
                    context,
                    ref,
                    SearchEntityKind.playlist,
                    p.providerId,
                    SearchSongLike(id: p.id, source: p.source),
                    playlist: p,
                  ),
                  onOpen: () => Navigator.of(context).push<void>(
                    MusicFlowPageRoute<void>(
                      context: context,
                      builder: (_) => RemotePlaylistPage(
                        playlist: p,
                        providerId: p.providerId,
                      ),
                    ),
                  ),
                ),
              )
              .toList(),
        );
    }
  }

  Widget _songList(
    BuildContext context,
    WidgetRef ref,
    List<SearchSong> songs,
  ) {
    final loc = AppLocalizations.of(context);
    if (songs.isEmpty) {
      return const SizedBox.shrink();
    }
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.only(
        left: context.musicFlowPageHorizontalPadding,
        right: context.musicFlowPageHorizontalPadding,
        bottom: includeBottomPadding
            ? context.musicFlowSpacing.xxl +
                  context.musicFlowShellBottomObstruction
            : 0,
      ),
      itemCount: songs.length,
      separatorBuilder: (_, _) => const SizedBox(height: 4),
      itemBuilder: (context, index) {
        final s = songs[index];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: <Widget>[
              if (s.cover.isNotEmpty)
                _thumb(s.cover)
              else
                const Icon(AppIcons.music, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(
                      [
                        s.artist,
                        s.platformLabel,
                      ].where((e) => e.isNotEmpty).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.musicFlowTypography.metadata.copyWith(
                        color: context.musicFlowColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              MusicFlowIconButton(
                icon: Remix.play_circle_line,
                label: loc.widgets_play,
                iconSize: 22,
                onPressed: () => playRemoteSearchSong(context, ref, s),
              ),
              MusicFlowIconButton(
                icon: Remix.add_circle_line,
                label: loc.search_add_to_library,
                iconSize: 22,
                onPressed: () => importSearchSong(context, ref, s),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _cardGrid(BuildContext context, WidgetRef ref, List<Widget> children) {
    if (children.isEmpty) return const SizedBox.shrink();
    final padding = EdgeInsets.only(
      left: context.musicFlowPageHorizontalPadding,
      right: context.musicFlowPageHorizontalPadding,
      bottom: includeBottomPadding
          ? context.musicFlowSpacing.xxl +
                context.musicFlowShellBottomObstruction
          : 0,
    );
    // 桌面端(medium/expanded):改为**自适应列数**网格,单格宽度收敛到 ~158,
    // 封面随之收敛到与主页面歌单封面(DiscoverPlaylistCard, 152 宽方封面,
    // 标题在下、副标题在最下的排列)一致,不再固定三列放大占满整窗。
    if (context.musicFlowWindowClass != MusicFlowWindowClass.compact) {
      return GridView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 158,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.7,
        ),
        children: children,
      );
    }
    // 移动端(compact):维持原三列网格,不做改动。
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 3,
      childAspectRatio: 0.7,
      padding: padding,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      children: children,
    );
  }

  Widget _thumb(String url) => ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: CoverArtImage(
      coverArtId: toCoverArtRef(url) ?? '',
      size: 48,
      requestSize: 96,
      fit: BoxFit.cover,
    ),
  );
}

/// 专辑卡片：全网(远端)与本地搜索结果共用同一视觉。
/// [showImport] 仅在远端可入库时显示「加入库」按钮；[showPlay] 控制播放按钮。
class SearchAlbumCard extends StatelessWidget {
  final SearchAlbum album;
  final VoidCallback onPlay;
  final VoidCallback onImport;
  final VoidCallback onOpen;
  final bool showImport;
  final bool showPlay;
  const SearchAlbumCard({
    super.key,
    required this.album,
    required this.onPlay,
    required this.onImport,
    required this.onOpen,
    this.showImport = true,
    this.showPlay = true,
  });

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final radius = context.musicFlowRadii.control;
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;
    return MusicFlowHoverFloat(
      borderRadius: radius,
      baseColor: colors.surface,
      hoverColor: colors.raised,
      baseShadows: musicFlowCardRestShadows(context),
      border: Border.all(color: colors.divider),
      builder: (context, hovered) => MusicFlowPressable(
        pressedOverlayColor: Colors.transparent,
        onPressed: onOpen,
        borderRadius: radius,
        child: ClipRRect(
          borderRadius: radius,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    MusicFlowHoverScale(
                      hovered: hovered,
                      scale: 1.05,
                      child: album.cover.isNotEmpty
                          ? CoverArtImage(
                              coverArtId: toCoverArtRef(album.cover) ?? '',
                              size: 120,
                              requestSize: 240,
                              fit: BoxFit.cover,
                            )
                          : ColoredBox(
                              color: colors.raised,
                              child: Center(
                                child: Icon(
                                  AppIcons.album,
                                  color: colors.muted,
                                ),
                              ),
                            ),
                    ),
                    if (showPlay || showImport)
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: Row(
                          children: <Widget>[
                            if (showPlay)
                              MusicFlowIconButton(
                                icon: Remix.play_circle_fill,
                                label: loc.widgets_play,
                                iconSize: 24,
                                foregroundColor: colors.accent,
                                onPressed: onPlay,
                              ),
                            if (showImport)
                              MusicFlowIconButton(
                                icon: Remix.add_circle_line,
                                label: loc.search_add_to_library,
                                iconSize: 22,
                                onPressed: onImport,
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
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
                        album.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    SizedBox(height: context.musicFlowSpacing.xxs),
                    Text(
                      album.artist.isNotEmpty
                          ? album.artist
                          : album.platformLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.musicFlowTypography.metadata.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 艺术家卡片：全网(远端)与本地搜索结果共用同一视觉。
class SearchArtistCard extends StatelessWidget {
  final SearchArtist artist;
  final VoidCallback onPlay;
  final VoidCallback onOpen;
  final bool showPlay;
  const SearchArtistCard({
    super.key,
    required this.artist,
    required this.onPlay,
    required this.onOpen,
    this.showPlay = true,
  });

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final radius = context.musicFlowRadii.control;
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;
    return MusicFlowHoverFloat(
      borderRadius: radius,
      baseColor: colors.surface,
      hoverColor: colors.raised,
      baseShadows: musicFlowCardRestShadows(context),
      border: Border.all(color: colors.divider),
      builder: (context, hovered) => MusicFlowPressable(
        pressedOverlayColor: Colors.transparent,
        onPressed: onOpen,
        borderRadius: radius,
        child: ClipRRect(
          borderRadius: radius,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    MusicFlowHoverScale(
                      hovered: hovered,
                      child: artist.avatar.isNotEmpty
                          ? ClipOval(
                              child: CoverArtImage(
                                coverArtId: toCoverArtRef(artist.avatar) ?? '',
                                size: 120,
                                requestSize: 240,
                                fit: BoxFit.cover,
                              ),
                            )
                          : ColoredBox(
                              color: colors.raised,
                              child: Center(
                                child: Icon(
                                  AppIcons.profile,
                                  color: colors.muted,
                                ),
                              ),
                            ),
                    ),
                    if (showPlay)
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: MusicFlowIconButton(
                          icon: Remix.play_circle_fill,
                          label: loc.widgets_play,
                          iconSize: 24,
                          foregroundColor: colors.accent,
                          onPressed: onPlay,
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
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
                        artist.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    SizedBox(height: context.musicFlowSpacing.xxs),
                    Text(
                      artist.platformLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.musicFlowTypography.metadata.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 歌单卡片：全网(远端)与本地搜索结果共用同一视觉。
class SearchPlaylistCard extends StatelessWidget {
  final SearchPlaylist playlist;
  final VoidCallback onPlay;
  final VoidCallback onOpen;
  final bool showPlay;
  const SearchPlaylistCard({
    super.key,
    required this.playlist,
    required this.onPlay,
    required this.onOpen,
    this.showPlay = true,
  });

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final radius = context.musicFlowRadii.control;
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;
    return MusicFlowHoverFloat(
      borderRadius: radius,
      baseColor: colors.surface,
      hoverColor: colors.raised,
      baseShadows: musicFlowCardRestShadows(context),
      border: Border.all(color: colors.divider),
      builder: (context, hovered) => MusicFlowPressable(
        pressedOverlayColor: Colors.transparent,
        onPressed: onOpen,
        borderRadius: radius,
        child: ClipRRect(
          borderRadius: radius,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    MusicFlowHoverScale(
                      hovered: hovered,
                      scale: 1.05,
                      child: playlist.cover.isNotEmpty
                          ? CoverArtImage(
                              coverArtId: toCoverArtRef(playlist.cover) ?? '',
                              size: 120,
                              requestSize: 240,
                              fit: BoxFit.cover,
                            )
                          : ColoredBox(
                              color: colors.raised,
                              child: Center(
                                child: Icon(
                                  AppIcons.playlist,
                                  color: colors.muted,
                                ),
                              ),
                            ),
                    ),
                    if (showPlay)
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: MusicFlowIconButton(
                          icon: Remix.play_circle_fill,
                          label: loc.widgets_play,
                          iconSize: 24,
                          foregroundColor: colors.accent,
                          onPressed: onPlay,
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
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
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    SizedBox(height: context.musicFlowSpacing.xxs),
                    Text(
                      playlist.trackCount.isNotEmpty
                          ? loc.search_song_count(playlist.trackCount)
                          : playlist.platformLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.musicFlowTypography.metadata.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
