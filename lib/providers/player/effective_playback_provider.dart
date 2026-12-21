import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/data/models/peer.dart'
    show castQueueItemToSong, songToQueueItem;
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/providers/cast/cast_peer_provider.dart';
import 'package:musicflow_client/providers/cast/dlna_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';

/// 统一「本机 / 后端投流 peer / 局域网 DLNA 直投」的播放状态与控制入口。
///
/// - 本机:进度/时长/播放态取 just_audio(playerProvider);
/// - 链路 A(服务端投屏,选中远端 peer):状态取 GET /v1/peers/:id/status 轮询结果,
///   控制命令 POST 到后端,由**后端**向设备投流——客户端不自行 SSDP/SOAP;
/// - 链路 B(局域网 DLNA 直投):状态取 dlna_cast_provider 轮询+插值结果,控制命令
///   由客户端的 DlnaManager 直接 SSDP/SOAP 下发给设备(仅本地中转取流/推流不同,
///   其余操作与前端显示基本复刻链路 A:全屏页的进度条/播放暂停/上下曲/跳转统一路由)。
final _dlnaCastingProvider = Provider<bool>((ref) {
  return ref.watch(dlnaCastProvider.select((s) => s.isCasting));
});

final effectivePositionProvider = Provider<Duration>((ref) {
  if (ref.watch(_dlnaCastingProvider)) {
    // 链路 B:500ms 插值 + 2s 轮询回写修正(对齐链路 A 的 smoothPosition)。
    // select 只取插值秒数：状态其他字段变化不触发本 provider 重建。
    final smooth = ref.watch(
      dlnaCastProvider.select((s) => s.smoothPositionSeconds),
    );
    return Duration(milliseconds: (smooth * 1000).round());
  }
  // select 只取「是否投屏 + 平滑进度」，status 其余字段变化不扩散。
  final cast = ref.watch(
    castPeerControllerProvider.select(
      (s) => (
        active: s.activePeer != null,
        smooth: s.smoothPositionSeconds,
      ),
    ),
  );
  if (cast.active) {
    // 平滑进度:250/500ms 插值 + 轮询回写修正。
    return Duration(milliseconds: (cast.smooth * 1000).round());
  }
  return ref.watch(playerProvider.select((state) => state.position));
});

final effectiveDurationProvider = Provider<Duration>((ref) {
  if (ref.watch(_dlnaCastingProvider)) {
    final duration = ref.watch(
      dlnaCastProvider.select((s) => s.status.duration),
    );
    return Duration(seconds: duration);
  }
  final cast = ref.watch(
    castPeerControllerProvider.select(
      (s) => (
        active: s.activePeer != null,
        duration: s.status.durationSeconds,
      ),
    ),
  );
  if (cast.active) {
    return Duration(milliseconds: (cast.duration * 1000).round());
  }
  return ref.watch(playerProvider.select((state) => state.duration));
});

final effectiveIsPlayingProvider = Provider<bool>((ref) {
  if (ref.watch(_dlnaCastingProvider)) {
    return ref.watch(
      dlnaCastProvider.select((s) => s.status.state == 'PLAYING'),
    );
  }
  final cast = ref.watch(
    castPeerControllerProvider.select(
      (s) => (active: s.activePeer != null, playing: s.status.playing),
    ),
  );
  if (cast.active) return cast.playing;
  return ref.watch(playerProvider.select((state) => state.isPlaying));
});

/// 当前选中目标正在播放的那首歌。
///
/// 「跟着歌走」的消费方（通知栏歌词、桌面歌词、封面）必须用它，而不是
/// `playerProvider.currentSong`：后者是**本机播放器**的当前歌，投屏时靠队列镜像
/// 间接对齐，切换目标的那一两拍仍是上一首（镜像尚未落地）—— 表现为「明明是设备
/// 上的歌，通知栏却挂着本机那首的歌词」。这里直接读目标设备的真源：
/// - 链路 B：DLNA 自己的投屏队列 + 游标；
/// - 链路 A：后端权威投屏队列 `castQueue[castIndex]`；
/// - 都没选：本机 `currentSong`（与原行为完全一致）。
///
/// 注意消费方要用 `select((s) => s?.id)` 订阅：投屏轮询每次都会重建 Song 对象，
/// 直接 watch 整个对象会让歌词每 2s 重拉一次。
final effectiveCurrentSongProvider = Provider<Song?>((ref) {
  if (ref.watch(_dlnaCastingProvider)) {
    final dlna = ref.watch(
      dlnaCastProvider.select(
        (s) => (currentIndex: s.currentIndex, queue: s.queue),
      ),
    );
    final index = dlna.currentIndex;
    if (index >= 0 && index < dlna.queue.length) {
      final track = dlna.queue[index];
      return Song(
        id: track.songId,
        title: track.title,
        artist: track.artist,
        album: track.album,
        duration: track.duration,
      );
    }
  }
  final cast = ref.watch(
    castPeerControllerProvider.select(
      (s) => (
        active: s.activePeer != null,
        index: s.castIndex,
        queue: s.castQueue,
      ),
    ),
  );
  if (cast.active && cast.index >= 0 && cast.index < cast.queue.length) {
    return castQueueItemToSong(cast.queue[cast.index]);
  }
  return ref.watch(playerProvider.select((s) => s.currentSong));
});

/// 当前控制目标名称：本机或设备名（对齐主项目前端 currentPeerName）。
String currentPlayerName(CastPeerState cast) => cast.targetName;

/// 「读 provider」的最小能力。
///
/// [WidgetRef]（UI 侧）与 [Ref]（Notifier 侧）都满足这个形状，而命令路由只用到
/// read。抽出来之后，通知栏在 Notifier 里就能**直接复用首页这套入口**，而不是
/// 再写一份「投屏/直投/本机」的三路分支 —— 两份实现迟早会因为只改了一处而漂移。
typedef ProviderRead = T Function<T>(ProviderListenable<T> provider);

/// 播放/暂停：链路 B 直投→指挥 DLNA 设备；投屏→命令后端；否则驱动本地播放器。
Future<void> toggleEffectivePlaybackWith(ProviderRead read) async {
  if (read(_dlnaCastingProvider)) {
    await read(dlnaCastProvider.notifier).toggle();
    return;
  }
  await read(castPeerControllerProvider.notifier).toggle();
}

/// [toggleEffectivePlaybackWith] 的 UI 入口（首页 / 迷你条 / 桌面歌词共用）。
Future<void> toggleEffectivePlayback(WidgetRef ref) =>
    toggleEffectivePlaybackWith(ref.read);

/// 确保「当前选中设备」在播。
///
/// 首页按钮是 toggle（图标反映状态，点一下必然翻转）；系统播控中心的 play 键
/// 表达的是「继续播放」这一确定意图，所以先看有效播放态再决定，避免状态短暂
/// 不同步（2s 轮询窗口）时把正在播的设备按停。
Future<void> resumeEffectivePlaybackWith(ProviderRead read) async {
  if (read(effectiveIsPlayingProvider)) return;
  await toggleEffectivePlaybackWith(read);
}

/// 播放模式循环切换：链路 B 直投→设备模式；投屏→后端；本机→本地播放器。
/// 对齐迷你播放条模式按钮的路由(mini_player onCyclePlayMode),
/// 桌面歌词浮窗模式按钮与迷你条共用本入口。
Future<void> cycleEffectivePlayModeWith(ProviderRead read) async {
  if (read(_dlnaCastingProvider)) {
    await read(dlnaCastProvider.notifier).cyclePlayMode();
    return;
  }
  final cast = read(castPeerControllerProvider);
  if (cast.activePeer != null) {
    await read(castPeerControllerProvider.notifier).cyclePlayMode();
    return;
  }
  await read(playerProvider.notifier).cyclePlaybackMode();
}

/// [cycleEffectivePlayModeWith] 的 UI 入口。
Future<void> cycleEffectivePlayMode(WidgetRef ref) =>
    cycleEffectivePlayModeWith(ref.read);

/// 暂停（定时停止等场景的显式暂停）:链路 B 直投→指挥 DLNA 设备暂停;
/// 链路 A 投屏→后端暂停;本机→本地暂停。cast_peer.pause() 内部无 activePeer
/// 时会自动回退到本机暂停,因此这里统一经由它即可。
Future<void> pauseEffectivePlaybackWith(ProviderRead read) async {
  if (read(_dlnaCastingProvider)) {
    await read(dlnaCastProvider.notifier).pause();
    return;
  }
  await read(castPeerControllerProvider.notifier).pause();
}

/// [pauseEffectivePlaybackWith] 的 UI 入口。
Future<void> pauseEffectivePlayback(WidgetRef ref) =>
    pauseEffectivePlaybackWith(ref.read);

/// 跳转进度。
Future<void> seekEffectivePlaybackWith(
  ProviderRead read,
  Duration position,
) async {
  // 路由留痕:三条链路的行为完全不同,排障第一问就是"这次 seek 走的哪条"。
  if (read(_dlnaCastingProvider)) {
    Logger.debugWithTag(
      'EFFECTIVE-SEEK',
      'seek ${position.inMilliseconds}ms → linkB direct-cast',
    );
    await read(dlnaCastProvider.notifier).seek(position.inSeconds);
    return;
  }
  final peer = read(castPeerControllerProvider).activePeer;
  Logger.debugWithTag(
    'EFFECTIVE-SEEK',
    'seek ${position.inMilliseconds}ms → ${peer == null ? 'local player (no cast peer)' : 'linkA remote peer=${peer.peerId}'}',
  );
  await read(castPeerControllerProvider.notifier).seek(position);
}

/// [seekEffectivePlaybackWith] 的 UI 入口。
Future<void> seekEffectivePlayback(WidgetRef ref, Duration position) =>
    seekEffectivePlaybackWith(ref.read, position);

/// 下一首。
Future<bool> nextEffectivePlaybackWith(ProviderRead read) async {
  if (read(_dlnaCastingProvider)) {
    await read(dlnaCastProvider.notifier).next();
    return true;
  }
  await read(castPeerControllerProvider.notifier).next();
  return true;
}

/// [nextEffectivePlaybackWith] 的 UI 入口。
Future<bool> nextEffectivePlayback(WidgetRef ref) =>
    nextEffectivePlaybackWith(ref.read);

/// 上一首。
Future<bool> previousEffectivePlaybackWith(ProviderRead read) async {
  if (read(_dlnaCastingProvider)) {
    await read(dlnaCastProvider.notifier).previous();
    return true;
  }
  await read(castPeerControllerProvider.notifier).previous();
  return true;
}

/// [previousEffectivePlaybackWith] 的 UI 入口。
Future<bool> previousEffectivePlayback(WidgetRef ref) =>
    previousEffectivePlaybackWith(ref.read);

/// **统一播放入口** —— 播放专辑/歌单/列表(对齐主项目前端 UI-routed playQueue):
/// - 投屏(选中远端 peer):命令**后端**以该队列在设备播放(客户端是远程遥控器);
/// - 本机:走 just_audio 本地播放。
///
/// [origin] 标记本次播放的来源（歌单/专辑/艺术家等），供封面「正在播放」
/// 指示器识别；为 null 时视为其它来源（首页随机/搜索等），清空封面指示。
Future<bool> playEffectiveQueue(
  WidgetRef ref,
  List<Song> songs, {
  int startIndex = 0,
  bool shuffleRandomStart = false,
  QueueOrigin? origin,
  /// 显式播放模式(如关键词漫游 `shuffle`):投屏主通道/兜底通道透传给后端,
  /// 让设备按该模式起播;本机歌单随机起播也据此请求服务端生成序列。
  String? playMode,
}) async {
  // 每次发起播放都覆盖来源标记：null → other（首页随机/搜索等无来源场景）。
  ref.read(queueOriginProvider.notifier).state =
      origin ?? const QueueOrigin(QueueOriginKind.other);
  // 链路 B(局域网 DLNA 直投):复用本机中转会话直接切队列播放,本人保持遥控器态。
  if (ref.read(_dlnaCastingProvider)) {
    return ref
        .read(dlnaCastProvider.notifier)
        .playQueueOnDevice(songs, startIndex: startIndex);
  }
  final cast = ref.read(castPeerControllerProvider);
  if (cast.activePeer != null) {
    // 主通道:服务端内容点播——只传「内容类型 + ID + 起始歌曲 ID」,由后端自行
    // 查库解析队列、按 songId 身份定位起点并投屏,客户端零上传。
    // 5000 首歌单的起播从「拉全量 + 推 2MB」压成一个几百字节的请求。
    final contentType = origin?.serverContentType;
    final contentId = origin?.id;
    if (contentType != null && contentId != null && contentId.isNotEmpty) {
      // 起点用**歌曲 ID（身份）**而非行号：与两侧排序无关，不需要任何投后校验。
      final startSongId =
          (startIndex >= 0 && startIndex < songs.length) ? songs[startIndex].id : null;
      final ok = await ref
          .read(castPeerControllerProvider.notifier)
          .playContentOnPeer(
            type: contentType,
            id: contentId,
            songId: startSongId,
            localItems:
                songs.map(songToQueueItem).toList(growable: false),
            localStartIndex: startIndex,
            playMode: playMode,
          );
      if (ok) return true;
      // 失败(内容已被删/服务端旧版无此端点)→ 回落整队推送。
    }
    return ref
        .read(castPeerControllerProvider.notifier)
        .playQueueOnPeer(songs, startIndex: startIndex, playMode: playMode);
  }
  // 本机随机播放歌单：取消客户端预洗/随机挑起点，改由服务端按逻辑 playlistId
  // 解析并生成智能随机序列；旧服务端（不返回权威序列）回退旧整队路径。
  final localMode = ref.read(playerProvider).playbackMode;
  final localShuffle = localMode == PlaybackMode.shuffle;
  final wantShuffle = localShuffle || playMode == 'shuffle';
  final playlistId = origin?.isPlaylist == true ? origin?.id : null;
  if (playlistId != null && playlistId.isNotEmpty && wantShuffle && songs.length > 1) {
    final controller = ref.read(castPeerControllerProvider.notifier);
    final serverStart = await controller.prepareLocalPlaylistShuffle(
      playlistId: playlistId,
      songs: songs,
    );
    if (serverStart != null) {
      controller.markLocalQueueSyncedFromServer(
        songs: serverStart.songs,
        entryKeys: serverStart.entryKeys,
        index: serverStart.startIndex,
        mode: 'shuffle',
      );
      if (!localShuffle) {
        await ref
            .read(playerProvider.notifier)
            .setPlaybackMode(PlaybackMode.shuffle);
      }
      await ref.read(playerProvider.notifier).playQueue(
            serverStart.songs,
            startIndex: serverStart.startIndex,
          );
      return true;
    }
  }
  // 旧服务端回退：旧端起播曲由客户端随机选出（服务端按全局默认窗口智能排序，
  // 当前曲锚点钉在序列头）；显式 playMode=shuffle 时本地也切到随机模式。
  if (playMode == 'shuffle' && !localShuffle) {
    await ref.read(playerProvider.notifier).setPlaybackMode(PlaybackMode.shuffle);
  }
  await ref
      .read(playerProvider.notifier)
      .playQueue(
        songs,
        startIndex: startIndex,
        shuffleRandomStart: shuffleRandomStart || wantShuffle,
      );
  return true;
}

/// **统一点歌入口**(对齐主项目前端 UI-routed playSong):
/// - 链路 B(局域网 DLNA 直投):指挥 DLNA 设备(复用本地中转,本机不出声);
/// - 投屏:命令后端在该设备播放(带队列上下文按整队播放,否则对齐 castPlaySong);
/// - 本机:走 just_audio。
Future<bool> playEffectiveSong(
  WidgetRef ref,
  Song song, {
  List<Song>? queue,
  int? index,
}) async {
  if (ref.read(_dlnaCastingProvider)) {
    return ref
        .read(dlnaCastProvider.notifier)
        .playSongOnDevice(song, queue: queue, index: index);
  }
  final cast = ref.read(castPeerControllerProvider);
  if (cast.activePeer != null) {
    // **「单曲路径」判据 = 手上没有「服务端能自行解析的队列上下文」**，
    // 与队列长度无关（历史用 `queue.length <= 1` 是错的）：
    // - 有 queue 且长度 > 1：调用方已给出整条本地队列（列表页点行）→ 走
    //   [playQueueOnPeer] 整队推送，保持与页面列表完全一致；
    // - 无 queue 或长度 <= 1：手上只有这一首，没有成形的队列 → 交给服务端
    //   按 songId 自行解析（单曲点播，零上传）。
    // 注意「歌单里只有一首」不等于「单曲路径」：那是**有歌单 ID 的播放队列**，
    // 走 playEffectiveQueue 的主通道（type=playlist），与本函数无关。
    final hasQueueContext = queue != null && queue.length > 1;
    if (!hasQueueContext && song.id.isNotEmpty) {
      final ok = await ref
          .read(castPeerControllerProvider.notifier)
          .playContentOnPeer(type: 'song', id: song.id, songId: song.id);
      if (ok) return true;
    }
    return ref
        .read(castPeerControllerProvider.notifier)
        .playSongOnPeer(song, queue: queue, index: index);
  }
  await ref
      .read(playerProvider.notifier)
      .playSong(song, queue: queue, index: index);
  return true;
}
