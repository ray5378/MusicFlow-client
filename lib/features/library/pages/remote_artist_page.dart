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

/// 远程平台艺术家预览页(对齐主项目前端 RemoteDetailDialog):
/// 点击搜索结果**不直接入库**,而是先拉取该艺术家歌曲预览,可「播放全部」直接播。
/// 歌曲行点击也是直接播放(stream-remote),不写入本地库。
class RemoteArtistPage extends ConsumerStatefulWidget {
  final SearchArtist artist;
  final String providerId;

  const RemoteArtistPage({
    super.key,
    required this.artist,
    required this.providerId,
  });

  @override
  ConsumerState<RemoteArtistPage> createState() => _RemoteArtistPageState();
}

class _RemoteArtistPageState extends ConsumerState<RemoteArtistPage> {
  late Future<List<Song>> _songsFuture;

  // [D-048] 修复：加载令牌，重试时自增，用于丢弃过期请求的结果。
  int _loadingNonce = 0;

  @override
  void initState() {
    super.initState();
    _songsFuture = _loadSongs();
  }

  Future<List<Song>> _loadSongs() async {
    final nonce = ++_loadingNonce;
    final repo = ref.read(searchRepositoryProvider);
    if (repo == null) return [];
    final songs = await repo.getCollectionSongs(
      SearchEntityKind.artist,
      widget.providerId,
      SearchSongLike(name: widget.artist.name),
    );
    // [D-048] 修复：过期请求（已被更新的重试取代）的结果作废，
    // UI 只由最新一次请求的 future 驱动，避免旧数据竞态。
    return nonce == _loadingNonce ? songs : const <Song>[];
  }

  void _reload() {
    // [D-048] 修复：先取 future 再同步 setState，避免 setState 闭包
    // 返回 Future 触发断言（重试按钮点了不刷新）。
    final future = _loadSongs();
    setState(() {
      _songsFuture = future;
    });
  }

  String get _originId =>
      'remote-artist:${widget.providerId}:${widget.artist.id}';

  QueueOrigin get _origin => QueueOrigin(QueueOriginKind.other, _originId);

  Future<void> _playAll(List<Song> songs) async {
    if (songs.isEmpty) return;
    await playEffectiveQueue(ref, songs, startIndex: 0, origin: _origin);
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final artist = widget.artist;
    return MusicFlowScaffold(
      topBar: MusicFlowTopBar.back(context: context, title: artist.name),
      body: FutureBuilder<List<Song>>(
        future: _songsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const MusicFlowMediaListSkeleton(count: 8);
          }
          if (snapshot.hasError) {
            return MusicFlowErrorState(
              title: loc.library_remote_load_failed,
              description: loc.library_remote_artist_load_failed_desc,
              actionLabel: loc.widgets_retry,
              onAction: _reload, // [D-048] 已修复：块体化 + loadingNonce 丢弃过期结果。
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
                  artist: artist,
                  songCount: songs.length,
                  playLabel: playToggle.label,
                  playIcon: playToggle.icon,
                  onPlayAll: () => playToggle.onPressed?.call(),
                ),
              ),
              if (songs.isEmpty)
                SliverToBoxAdapter(
                  child: MusicFlowEmptyState(
                    title: loc.library_no_playable_songs,
                    description: loc.library_remote_artist_empty_desc,
                    icon: AppIcons.profile,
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
                        'remote-artist-song-${song.id}-$index',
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
    required this.artist,
    required this.songCount,
    required this.onPlayAll,
    required this.playLabel,
    required this.playIcon,
  });

  final SearchArtist artist;
  final int songCount;
  final VoidCallback onPlayAll;
  final String playLabel;
  final IconData playIcon;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final cover = artist.avatar.isNotEmpty
        ? ClipOval(
            child: CoverArtImage(
              coverArtId: toCoverArtRef(artist.avatar) ?? '',
              size: 120,
              requestSize: 240,
              fit: BoxFit.cover,
            ),
          )
        : Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: context.musicFlowColors.surface,
            ),
            child: const Center(child: Icon(AppIcons.profile, size: 40)),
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
                      artist.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.musicFlowTypography.headline,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      <String>[
                        if (songCount > 0)
                          loc.discover_track_count(songCount.toString()),
                        if (artist.platformLabel.isNotEmpty)
                          artist.platformLabel,
                      ].where((e) => e.isNotEmpty).join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.musicFlowTypography.metadata.copyWith(
                        color: context.musicFlowColors.muted,
                      ),
                    ),
                    const SizedBox(height: 14),
                    MusicFlowButton.primary(
                      label: playLabel,
                      leadingIcon: playIcon,
                      onPressed: onPlayAll,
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
