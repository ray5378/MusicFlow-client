import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/offline/offline_cache_manager.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/offline/offline_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';
import 'package:musicflow_client/features/library/widgets/play_all_toggle.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';

/// 「已缓存音乐」页：按歌单样式展示离线缓存的歌曲，支持逐首播放与「全部播放」。
class OfflineCachedSongsPage extends ConsumerStatefulWidget {
  const OfflineCachedSongsPage({super.key});

  @override
  ConsumerState<OfflineCachedSongsPage> createState() =>
      _OfflineCachedSongsPageState();
}

class _OfflineCachedSongsPageState
    extends ConsumerState<OfflineCachedSongsPage> {
  /// 离线缓存页播放队列的来源标识（用于「播放全部」按钮切换暂停/继续）。
  static const _originId = 'collection:offline-cached-songs';
  static const _origin = QueueOrigin(QueueOriginKind.other, _originId);

  List<CachedSongInfo> _songs = const [];
  // 全量转换只做一次:itemBuilder 直接下标取,避免每次 build/滚动把整张表重建 N 次。
  List<Song> _songView = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _reload();
    // 播放新的歌曲会触发后台缓存新增条目，切歌时刷新列表。
    // initState 阶段只能使用 ref.listenManual（ref.listen 仅在 build 内合法）。
    ref.listenManual<PlayerState>(playerProvider, (_, next) {
      if (next.currentSong?.id != null) _reload();
    });
  }

  Future<void> _reload() async {
    await ref.read(offlineCacheReadyProvider.future);
    if (!mounted) return;
    final cache = ref.read(offlineCacheManagerProvider);
    setState(() {
      _songs = cache.cachedSongs;
      _songView = [
        for (final info in _songs)
          Song(
            id: info.songId,
            title: info.title,
            artist: info.artist.isEmpty ? null : info.artist,
            album: info.album,
            coverArt: info.coverArt,
            duration: info.durationSeconds,
            starred: false,
          ),
      ];
      _loaded = true;
    });
  }

  List<Song> _toSongs() => _songView;

  Future<void> _playAll() async {
    final songs = _toSongs();
    if (songs.isEmpty) return;
    await playEffectiveQueue(ref, songs, origin: _origin);
  }

  Future<void> _playAt(int index) async {
    final songs = _toSongs();
    if (songs.isEmpty || index >= songs.length) return;
    await playEffectiveQueue(ref, songs, startIndex: index, origin: _origin);
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final totalBytes = _songs.fold<int>(0, (sum, s) => sum + s.size);
    final count = _songs.length;
    final currentSongId = ref.watch(
      playerProvider.select((s) => s.currentSong?.id),
    );
    final queueOrigin = ref.watch(queueOriginProvider);
    final isNowPlaying = queueOrigin?.matchesCollectionId(_originId) ?? false;
    final isPlaying = isNowPlaying
        ? ref.watch(effectiveIsPlayingProvider)
        : false;

    return MusicFlowScaffold(
      topBar: MusicFlowTopBar.back(
        context: context,
        title: loc.offline_cache_cached_songs_title,
        subtitle: count == 0
            ? null
            : loc.offline_cache_song_subtitle(count, _formatBytes(totalBytes)),
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : _songs.isEmpty
          ? _buildEmpty(loc)
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: _songs.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return _buildPlayAllHeader(
                    loc,
                    totalBytes,
                    isNowPlaying: isNowPlaying,
                    isPlaying: isPlaying,
                  );
                }
                final info = _songs[index - 1];
                return MusicFlowSongRow(
                  song: _songView[index - 1],
                  index: index,
                  isCurrent: info.songId == currentSongId,
                  onPressed: () => unawaited(_playAt(index - 1)),
                  onMorePressed: null,
                  showMoreButton: false,
                );
              },
            ),
    );
  }

  Widget _buildPlayAllHeader(
    AppLocalizations loc,
    int totalBytes, {
    required bool isNowPlaying,
    required bool isPlaying,
  }) {
    final playToggle = resolvePlayAllToggle(
      loc: loc,
      isNowPlaying: isNowPlaying,
      isPlaying: isPlaying,
      onPlay: _songs.isEmpty ? null : () => unawaited(_playAll()),
      onTogglePlayback: () => unawaited(toggleEffectivePlayback(ref)),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        MediaQuery.paddingOf(context).bottom > 0 ? 8 : 4,
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              loc.offline_cache_song_count(_songs.length),
              style: context.musicFlowTypography.metadata.copyWith(
                color: context.musicFlowColors.muted,
              ),
            ),
          ),
          MusicFlowButton.primary(
            label: playToggle.label,
            leadingIcon: playToggle.icon,
            onPressed: playToggle.onPressed,
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(AppLocalizations loc) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              AppIcons.offline,
              size: 56,
              color: context.musicFlowColors.muted,
            ),
            SizedBox(height: context.musicFlowSpacing.md),
            Text(
              loc.offline_cache_cached_songs_empty,
              textAlign: TextAlign.center,
              style: context.musicFlowTypography.metadata.copyWith(
                color: context.musicFlowColors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
