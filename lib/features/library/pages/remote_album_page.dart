import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/utils/cover_ref_security.dart';
import 'package:musicflow_client/data/models/search.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/repositories/search_repository.dart';
import 'package:musicflow_client/features/library/widgets/library_collection_components.dart';
import 'package:musicflow_client/features/library/widgets/play_all_toggle.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';
import 'package:musicflow_client/providers/library/search_provider.dart';
import 'package:musicflow_client/widgets/cover_art_image.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';
import 'package:musicflow_client/features/player/widgets/song_options_sheet.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/features/search/search_actions.dart';

/// 远程平台专辑预览页(对齐主项目前端 RemoteDetailDialog):
/// 点击搜索结果**不直接入库**,而是先拉取专辑内歌曲预览,可「播放全部」直接播,
/// 「加入库」才走异步导入。歌曲行点击也是直接播放(stream-remote),不写入本地库。
class RemoteAlbumPage extends ConsumerStatefulWidget {
  final SearchAlbum album;
  final String providerId;

  const RemoteAlbumPage({
    super.key,
    required this.album,
    required this.providerId,
  });

  @override
  ConsumerState<RemoteAlbumPage> createState() => _RemoteAlbumPageState();
}

class _RemoteAlbumPageState extends ConsumerState<RemoteAlbumPage> {
  late Future<List<Song>> _songsFuture;

  @override
  void initState() {
    super.initState();
    _songsFuture = _loadSongs();
  }

  Future<List<Song>> _loadSongs() async {
    final repo = ref.read(searchRepositoryProvider);
    if (repo == null) return [];
    return repo.getCollectionSongs(
      SearchEntityKind.album,
      widget.providerId,
      SearchSongLike(id: widget.album.id, source: widget.album.source),
    );
  }

  // [D-057] 已修复：`_reload` 改为块体，先取 future 再同步 setState，
  // 闭包不再返回 Future，重试按钮在 debug 下同样可用。
  void _reload() {
    final future = _loadSongs();
    setState(() {
      _songsFuture = future;
    });
  }

  String get _originId =>
      'remote-album:${widget.providerId}:${widget.album.id}';

  QueueOrigin get _origin => QueueOrigin(QueueOriginKind.other, _originId);

  Future<void> _playAll(List<Song> songs) async {
    if (songs.isEmpty) return;
    await playEffectiveQueue(ref, songs, startIndex: 0, origin: _origin);
  }

  Future<void> _addToLibrary() async {
    await importSearchAlbum(context, ref, widget.album);
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final album = widget.album;
    return MusicFlowScaffold(
      topBar: MusicFlowTopBar.back(context: context, title: album.name),
      body: FutureBuilder<List<Song>>(
        future: _songsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const MusicFlowMediaListSkeleton(count: 8);
          }
          if (snapshot.hasError) {
            return MusicFlowErrorState(
              title: loc.library_remote_load_failed,
              description: loc.library_remote_album_load_failed_desc,
              actionLabel: loc.widgets_retry,
              onAction: () => _reload(),
            );
          }
          final songs = snapshot.data ?? [];
          final queueOrigin = ref.watch(queueOriginProvider);
          final isNowPlaying =
              queueOrigin?.matchesCollectionId(_originId) ?? false;
          final isPlaying = isNowPlaying
              ? ref.watch(effectiveIsPlayingProvider)
              : false;
          final playToggle = resolvePlayAllToggle(
            loc: loc,
            isNowPlaying: isNowPlaying,
            isPlaying: isPlaying,
            onPlay: songs.isEmpty ? null : () => _playAll(songs),
            onTogglePlayback: () => toggleEffectivePlayback(ref),
          );
          return CustomScrollView(
            slivers: <Widget>[
              SliverToBoxAdapter(
                child: _Header(
                  album: album,
                  songCount: songs.length,
                  playLabel: playToggle.label,
                  playIcon: playToggle.icon,
                  onPlayAll: () => playToggle.onPressed?.call(),
                  onAddToLibrary: songs.isEmpty ? null : _addToLibrary,
                ),
              ),
              if (songs.isEmpty)
                SliverToBoxAdapter(
                  child: MusicFlowEmptyState(
                    title: loc.library_no_playable_songs,
                    description: loc.library_remote_album_empty_desc,
                    icon: AppIcons.album,
                    padding: EdgeInsets.all(32),
                  ),
                )
              else
                SliverList(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final song = songs[index];
                    // 当前播放歌曲 id：识别正在播放的歌曲行（封面叠加跳动竖条）。
                    final currentSongId = ref.watch(
                      playerProvider.select((state) => state.currentSong?.id),
                    );
                    return SongListItem(
                      key: ValueKey<String>(
                        'remote-album-song-${song.id}-$index',
                      ),
                      song: song,
                      index: index,
                      variant: SongListItemVariant.standard,
                      isCurrent: song.id == currentSongId,
                      isPreview: song.isPreview,
                      onTap: () => playEffectiveQueue(
                        ref,
                        songs,
                        startIndex: index,
                        origin: _origin,
                      ),
                      onLongPress: () =>
                          showSongOptionsSheet(context: context, song: song),
                    );
                  }, childCount: songs.length),
                ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height:
                      context.musicFlowSpacing.xxl +
                      context.musicFlowShellBottomObstruction,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.album,
    required this.songCount,
    required this.onPlayAll,
    required this.onAddToLibrary,
    required this.playLabel,
    required this.playIcon,
  });

  final SearchAlbum album;
  final int songCount;
  final VoidCallback onPlayAll;
  final VoidCallback? onAddToLibrary;
  final String playLabel;
  final IconData playIcon;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final cover = album.cover.isNotEmpty
        ? ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: CoverArtImage(
              coverArtId: toCoverArtRef(album.cover) ?? '',
              size: 120,
              requestSize: 240,
              fit: BoxFit.cover,
            ),
          )
        : Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: context.musicFlowColors.surface,
            ),
            child: const Center(child: Icon(AppIcons.album, size: 40)),
          );

    return Padding(
      padding: EdgeInsets.all(context.musicFlowSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox.square(dimension: 120, child: cover),
              SizedBox(width: context.musicFlowSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      album.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.musicFlowTypography.headline,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      <String>[
                        if (album.artist.isNotEmpty) album.artist,
                        if (songCount > 0)
                          loc.discover_track_count(songCount.toString()),
                        if (album.platformLabel.isNotEmpty) album.platformLabel,
                      ].where((e) => e.isNotEmpty).join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.musicFlowTypography.metadata.copyWith(
                        color: context.musicFlowColors.muted,
                      ),
                    ),
                    const SizedBox(height: 14),
                    // 与 MusicFlowMediaActions 同源的窄屏自适应:
                    // 容器宽 < 340 或字号 ≥20 → 双按钮垂直堆叠;
                    // 否则双按钮 Row 各 Expanded 一半,文字自动收缩显示全。
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final scaledLabelSize = MediaQuery.textScalerOf(context)
                            .scale(
                              context.musicFlowTypography.label.fontSize ?? 13,
                            );
                        final stackActions =
                            constraints.maxWidth < 340 || scaledLabelSize >= 20;
                        final playAll = MusicFlowButton.primary(
                          label: playLabel,
                          leadingIcon: playIcon,
                          expand: true,
                          onPressed: onPlayAll,
                        );
                        final addToLib = MusicFlowButton.secondary(
                          label: loc.library_add_to_library,
                          leadingIcon: AppIcons.playlistAdd,
                          expand: true,
                          onPressed: onAddToLibrary,
                        );
                        if (stackActions) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              playAll,
                              SizedBox(height: context.musicFlowSpacing.xs),
                              addToLib,
                            ],
                          );
                        }
                        return Row(
                          children: <Widget>[
                            Expanded(child: playAll),
                            SizedBox(width: context.musicFlowSpacing.sm),
                            Expanded(child: addToLib),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: context.musicFlowSpacing.sm),
        ],
      ),
    );
  }
}
