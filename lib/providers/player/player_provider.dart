import 'dart:async';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:musicflow_client/core/l10n/localizations.dart';
import 'package:musicflow_client/core/network/address_pool.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/models/peer.dart';
import 'package:musicflow_client/data/models/audio_quality.dart';
import 'package:musicflow_client/data/models/server_address.dart';
import 'package:musicflow_client/data/sources/subsonic_api_client.dart';
import 'package:musicflow_client/data/sources/local_storage.dart';
import 'package:musicflow_client/data/repositories/music_repository.dart';

import 'package:musicflow_client/core/network/connectivity_monitor.dart';
import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/core/design/components/music_flow_message.dart';
import 'package:musicflow_client/core/utils/network_error_notifier.dart';
import 'package:musicflow_client/core/utils/toast_notifier.dart';
import 'package:musicflow_client/core/utils/server_url_security.dart';
import 'package:musicflow_client/core/player/server_shuffle_sequence.dart';
import 'package:musicflow_client/core/player/shuffle_queue_indexer.dart';
import 'package:musicflow_client/core/player/playback_payload.dart';
import 'package:musicflow_client/core/player/audio_load_config.dart';
import 'package:musicflow_client/core/services/audio_handler_service.dart';
import 'package:musicflow_client/core/services/smtc_service.dart';

import 'package:musicflow_client/providers/api/music_provider.dart';
import 'package:musicflow_client/providers/api/api_provider.dart';
import 'package:musicflow_client/providers/cast/cast_peer_provider.dart';
// 通知栏与首页共用「当前选中的控制目标」判定（链路 B 直投优先于链路 A 投屏）。
// 与 cast_peer_provider 之间是双向 import —— Dart 允许，且两边都只在方法体内
// 使用对方符号，不存在顶层初始化顺序依赖。
import 'package:musicflow_client/providers/cast/dlna_provider.dart';
import 'package:musicflow_client/providers/player/audio_quality_provider.dart';
import 'package:musicflow_client/providers/player/crossfade_provider.dart';
// 通知栏的控制命令直接转调首页那套 effective 入口（同一份实现，不另写分支）。
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/api/gd_music_provider.dart';
import 'package:musicflow_client/providers/offline/offline_cache_daemon.dart';
import 'package:musicflow_client/providers/offline/offline_provider.dart';
import 'package:musicflow_client/providers/offline/offline_cache_settings_provider.dart';
import 'package:musicflow_client/core/offline/offline_cache_manager.dart';
import 'package:musicflow_client/core/player/next_track_memory_prefetch.dart';
import 'package:musicflow_client/providers/library/library_provider.dart';
import 'package:musicflow_client/providers/ui/app_visibility_provider.dart';

export 'package:musicflow_client/providers/player/player_state.dart';
export 'package:musicflow_client/providers/player/favorite_scrobble_handler.dart';
// ADR-2 阶段 2b-2：轮询契约常量随驱动迁至独立库，此处转发保持既有 import 兼容。
export 'package:musicflow_client/providers/player/player_position_polling.dart'
    show kPositionPollBaseInterval, kHiddenPollDecimation;
import 'package:musicflow_client/providers/player/player_state.dart';
import 'package:musicflow_client/providers/player/shuffle_history.dart';
import 'package:musicflow_client/providers/player/favorite_scrobble_handler.dart';
import 'package:musicflow_client/providers/player/player_seek_policy.dart';
// ADR-2 阶段 1：看门狗 / 队列纯策略外提（详见对应文件头注释）。
import 'package:musicflow_client/providers/player/player_watchdog_policy.dart';
import 'package:musicflow_client/providers/player/player_queue_policy.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';
import 'package:musicflow_client/providers/player/player_session_persister.dart'
    show PlaybackSessionPersister, PlaybackSessionPersisterHost;
import 'package:musicflow_client/providers/player/player_position_polling.dart';
import 'package:musicflow_client/providers/player/transcoded_stream_seek.dart';
part 'player_platform_helpers.dart';
part 'player_stream_source.dart';
part 'player_playback_helpers.dart';
part 'player_crossfade.dart';
part 'player_shuffle_queue.dart';
part 'player_seek.dart';


/// 播放器 Provider
///
/// ADR-2 阶段 3c：`同步通知 Provider` → `NotifierProvider`。
///
/// ⚠️ 两者的 `ref.invalidate` 语义**不同**（这正是本次迁移的核心）：
///  · 旧的 `同步通知 Provider`：invalidate 会**整体重建 notifier 实例**，
///    挂在构造函数里的音频播放器 / AudioHandler / SMTC / 订阅 / 定时器随
///    `dispose()` 一起收掉，天然干净。
///  · 现在的 `NotifierProvider`：invalidate **复用同一个 notifier 实例、只重跑
///    `build()`**（见 riverpod 源码 `Notifier.build` 的注释：`Its instance will
///    be preserved between executions of build`）。于是「逐 run 建立的资源」若不
///    显式重建/拆卸，就会被旧实例继续持有，旧 run 的在途异步回调还可能往新 run
///    的 state 里写脏数据 —— 上次这块整体回滚就是因为这个。
/// 所以逐 run 资源一律在 [PlayerNotifier.build] 里重建，清理统一挂
/// `ref.onDispose`（riverpod 会在重跑 build 前先跑上一轮的 dispose 监听），再用
/// 世代令牌让上一轮启动的异步任务醒来即早退。详见 build() / _teardownRun()。
final playerProvider = NotifierProvider<PlayerNotifier, PlayerState>(
  _PlayerNotifierImpl.new,
);

/// 播放器状态管理器
abstract class PlayerNotifier extends Notifier<PlayerState>
    implements
        PlaybackSessionPersisterHost,
        PlaybackPositionPollingHost {
  /// `Ref` 别名转发：`Notifier` 基类自带 `ref`（内容等同于旧模型经构造函数
  /// 注入的那个 `Ref`，指向同一个 provider element），这里换个名字保持全仓
  /// 既有 `_ref.xxx` 调用面不变 —— 迁移只换生命周期模型，不动调用点。
  Ref get _ref => ref;

  /// 权威收藏列表缓存。由 playerProvider 主体对 starredProvider 的持久
  /// ref.listen 持续刷新（fireImmediately + 库切换自动跟随）。autoDispose
  /// provider 不能靠 ref.read 取值——无监听者时读完即回收，值永远拿不到。
  StarredResult? _authoritativeStarred;

  /// 供 playerProvider 主体回调缓存最新收藏列表（见 playerProvider 定义处）。
  void cacheAuthoritativeStarred(StarredResult? result) {
    _authoritativeStarred = result;
  }

  // ── 位置轮询驱动宿主转发（ADR-2 阶段 2b-2）───────────────────────────
  // PlaybackPositionPollingHost 窄接口实现：把库私有成员以稳定命名转发给
  // player_position_polling.dart 的驱动 mixin。逻辑不在此处，仅做访问接线。

  @override
  bool readIsRenderingActive() {
    try {
      return _ref.read(isRenderingActiveProvider);
    } catch (_) {
      // 容器未就绪等异常按「可见」处理：宁可按原 500ms 轮询，也不因一次
      // 读取失败把看门狗拖慢。
      return true;
    }
  }

  @override
  Duration logicalPlayerPosition(Duration sourcePosition) =>
      _logicalPlayerPosition(sourcePosition);

  @override
  bool shouldPreserveSeekPosition() => _shouldPreserveSeekPosition();

  @override
  DateTime? get seekSettleUntil => _seekSettleUntil;
  @override
  set seekSettleUntil(DateTime? value) => _seekSettleUntil = value;

  @override
  bool get expectingAutoplay => _expectingAutoplay;
  @override
  set expectingAutoplay(bool value) => _expectingAutoplay = value;

  @override
  int? get streamLoadInFlightGeneration => _streamLoadInFlightGeneration;
  @override
  set streamLoadInFlightGeneration(int? value) =>
      _streamLoadInFlightGeneration = value;

  @override
  String? get streamLoadInFlightSongId => _streamLoadInFlightSongId;
  @override
  set streamLoadInFlightSongId(String? value) =>
      _streamLoadInFlightSongId = value;

  @override
  int? get streamLoadInFlightSinceMs => _streamLoadInFlightSinceMs;
  @override
  set streamLoadInFlightSinceMs(int? value) =>
      _streamLoadInFlightSinceMs = value;

  @override
  Duration get sourcePositionOffset => _sourcePositionOffset;

  @override
  void markCompletionHandling(String songId) {
    _isHandlingCompletion = true;
    _completionHandlingSongId = songId;
  }

  @override
  void playDbg(String message) => _playDbg(message);

  @override
  void seekDbg(String message) => _seekDbg(message);

  @override
  Future<void> onSongCompleted(String completedSongId) =>
      _onSongCompleted(completedSongId);

  @override
  void handlePlaybackError(String? songId) => _handlePlaybackError(songId);

  AudioPlayer? _audioPlayer;
  MusicFlowAudioHandler? _audioHandler;

  /// Windows SMTC（系统音量浮层/锁屏媒体卡片）。仅 Windows 平台初始化。
  SmtcService? _smtc;

  /// 当前音频处理器（后台服务中初始化）。供 DLNA 等注册「任务被手动清理」回调，
  /// 以便在用户划掉 App 时释放各自的后台保活。
  MusicFlowAudioHandler? get audioHandler => _audioHandler;
  StreamSubscription<NetworkType>? _networkTypeSubscription;
  final Random _random = Random();
  // 随机「上一步/下一步」历史栈与「一轮内不重复 + 预缓存一致性」索引决策收拢到
  // 纯 Dart：真实切歌(next/previous)与预缓存复用同一出口,避免各自独立抽随机
  // 导致「缓存的下一首 ≠ 实际播的下一首」;back/forward 导航与本轮标记统一维护。
  final ShuffleHistory _shuffleHistory = ShuffleHistory();
  final ShuffleQueueIndexer _shuffleQueueIndexer = ShuffleQueueIndexer();
  final PlaybackPayloadEncoder _payloadEncoder = PlaybackPayloadEncoder();
  Duration? _pendingSeekPosition;
  String? _pendingSeekSongId;
  String? _currentStreamUrl;
  String? _currentStreamSongId;
  String? _currentStreamFormat;
  int? _currentStreamMaxBitRate;
  String? _loadedSourceSongId;
  int _sourceGeneration = 0;
  int _seekRequestGeneration = 0;
  int _transportRequestGeneration = 0;
  int? _activeSeekGeneration;
  String? _activeSeekSongId;
  bool _isApplyingPendingSeek = false;
  bool _seekByReloadStream = false;
  Duration _sourcePositionOffset = Duration.zero;
  String? _forcedNextSongId;
  int? _forcedNextIndex;
  ProcessingState? _lastProcessingStateForDebug;
  bool _isHandlingCompletion = false;
  String? _completionHandlingSongId;
  /// 下一首内存预取（关闭离线缓存时的在线加速通道）。
  /// 见 core/player/next_track_memory_prefetch.dart：不写磁盘、不碰离线缓存。
  final NextTrackMemoryPrefetch _nextTrackMemoryPrefetch =
      NextTrackMemoryPrefetch();

  /// seek 落位宽限:reload-stream 重拉成功后,新源 source 从余数(<1s)起步,
  /// 0 秒卡死看门狗会误判「卡在起点」而 playSong 从头重载(再犯则 next 跳歌),
  /// 近末尾守卫也可能把「刚 seek 到尾段 + 尾包未到」当完成切歌。
  /// 置位后宽限 15s:期间不累计 _startupStuckTicks、不计近末尾完成;source
  /// 一旦前进过 1500ms 即提前解除;到期自动解除,真卡死仍由看门狗接力。
  /// 切歌(playSong/预览起播经 _clearStreamContext)即清除,不污染下一首。
  /// 宽限时长见 `_kSeekSettleWindow`（T08 起由魔法数抽为命名常量）。
  DateTime? _seekSettleUntil;

  /// 期望正在自动播放（尚未被用户暂停）的意图标记。
  /// 仅在 playSong(autoPlay:true) 时置位、用户暂停时清除。
  /// 必要性：若底层 setSource(网络/缓存/转码)卡住不返回,play() 永远
  /// 不被调用,just_audio 的 `player.playing` 恒为 false,0 秒卡死看门狗
  /// (仅当 playing=true 才累计)会永不触发——正是「切下一首再切回」能恢复、
  /// 而看门狗却放任不管的根因。此标记让看门狗在「想播但还没真正开始播」
  /// 的阶段也能累计,覆盖源加载挂起这一最常被漏掉的场景。
  bool _expectingAutoplay = false;

  /// 恢复发起的本机起播在源就绪后仍可能要补一次 pause（autoPlay:false）。
  /// 恢复是 fire-and-forget，源就绪时恢复租约可能已结束；用这个标记把
  /// 「本次起播收尾不许下发远端」延续到用户真正操作播放/暂停为止。
  bool _restoreSuppressRemotePause = false;

  /// 在途网络流加载标记（batch44 抗断网配套，2026-10-08）。
  ///
  /// 背景：服务端对取流失败的新歌会**挂起请求自动重试**（前 1 分钟每 10s
  /// →之后每分钟→总窗口 30 分钟）才显式失败。窗口内 `player.setUrl` 一直
  /// 不返回，位置停在起点 —— 「0 秒卡死看门狗」会把它误判成卡死：6s reload、
  /// 12s 再 reload、18s 放弃跳歌；且每次 reload 都会拆掉在途请求、让服务端
  /// **重开整个 30 分钟重试窗口**，彻底破坏挂起重试语义（也是无节流紧凑
  /// 重试，D-058 教训）。这里记录当前在途的网络流加载（generation+songId），
  /// 看门狗据此对「当前曲流加载在途」延迟介入：不 reload、不跳歌，等服务端
  /// 窗口自行落定 —— 成功则出声、位置前进自然解除；显式失败则 setUrl 抛错，
  /// 照常走播放失败路径（转码重试 → _handlePlaybackError 自动跳歌）。
  /// generation 守卫防止慢在途请求的收尾清掉新加载的标记。
  int? _streamLoadInFlightGeneration;
  String? _streamLoadInFlightSongId;

  /// 当前在途网络流加载的起始时刻（毫秒时间戳，与 [_streamLoadInFlightSongId]
  /// 同生同灭）。用于给「抗断网延后」加一道**上限**：服务端重试窗口本意是长时间
  /// 挂起自愈，但 Windows(media_kit) 后端偶发 `setUrl` **永不返回**（既不
  /// resolve 也不 reject），此时无上限的延后会让「0 秒卡死看门狗」永远按兵不动
  /// —— 播放彻底冻结在 0 秒且无任何恢复途径（用户主诉「Windows 卡死在歌曲开头、
  /// Android 正常」）。超过上限后放行看门狗自愈，避免永久冻结。
  int? _streamLoadInFlightSinceMs;

  /// 本轮卡死是否已用「重建 AudioPlayer」兜底过（防无限重建）。
  /// 真正出声（_syncPlaybackAfterSourceReady）或 run 拆卸时清零。
  bool _nativePlayerRebuiltForStuck = false;

  /// 抗断网延后**兜底**上限（三档中的最后一档：既非 idle 停滞、也非 loading
  /// 无进展的其余情形，例如平台报告 `buffering` 等）。
  ///
  /// 保持 batch44「窗口内不拆在途请求」的长等待语义：真实重试窗口 ≤30min 内
  /// 必然落定（成功出流或显式失败），故取 30min 作为**安全网**——既不改变
  /// batch44 的实际行为，又保证在途标记不会「永久」为真。
  @visibleForTesting
  @override
  int debugStreamLoadLoadingCeilingMs = kStreamLoadFallbackCeilingMs;

  /// 「平台未接管音源」判定的**短上限**（idle 停滞情形）。
  ///
  /// Windows(media_kit/libmpv) 在拿到非法响应（如反代回 502 / 请求被中断）时，
  /// 会把 `processingState` 置为 [ProcessingState.idle]，并且**永不**把 `setUrl`
  /// 的 Future 置为终态（既不 resolve 也不 reject）；同时 `playing` 仍为 true、
  /// 位置停在 0、`duration` 为 0。这与「服务端挂起重试窗口」（应为 `loading`）
  /// 是可区分的两种形态。若对 idle 也沿用长等待，0 秒卡死看门狗会被无限期搁置
  /// → 播放永久冻结在 0 秒。
  ///
  /// 取 25s：覆盖服务端同步首字节链路最坏「换源 [kServerStreamFallbackSyncBudgetMs]
  /// (15s) + 整曲缓冲首字节等待 [kServerStreamBufferHeadWaitMs](8s) + 余量」，
  /// 仍远小于 loading 档与兜底档，能在真卡死时尽快自愈。
  /// 跨仓契约：必须 ≥ 换源预算 + 头等待 + [kStreamLoadHeadWaitAlignmentMarginMs]，
  /// 否则会抢在服务端合法换源/缓冲窗口内判死。
  @visibleForTesting
  @override
  int debugStreamLoadIdleStuckCeilingMs = kStreamLoadIdleCeilingMs;

  /// 「平台已接管音源但等不到数据」判定的**中上限**（loading 停滞、位置零前进）。
  ///
  /// just_audio_media_kit 给 libmpv 传 **`network-timeout=0`（无限等网络）**：反代/
  /// 上游慢、或反代 10s 超时把连接搞坏时，libmpv **不报错**，只长期停在
  /// `loading@0:00` 等数据；此时 `processingState` 为 [ProcessingState.loading]
  /// （非 idle），`setUrl` 的 Future 亦不置终态。若把 loading 整体当作「合法长等待」
  /// 沿用 30min 兜底，就会**永久卡死**（用户实测：歌单第一首卡在开始、手动切歌才
  /// 恢复；第一首无预取、只能冷抓）。
  ///
  /// 取 45s：合法冷启动最坏 = 同步换源 15s + 头等待 8s + ffmpeg 首字节 15s = 38s，
  /// 取 45s（+7s 余量）不误杀慢歌，又能救 loading 卡死。超界同样清在途标记，交给既有
  /// 升级链（reload → 判死歌 → 跳下一首）。
  ///
  /// ⚠ 判别**只看位置零前进**（`sourcePlayerPos <= 1.5s`），**不看** `duration == 0`：
  /// libmpv/flac 一打开就带总时长，`duration` 很快非 0，若当必要条件看门狗会被解除。
  @visibleForTesting
  @override
  int debugStreamLoadNoProgressCeilingMs = kStreamLoadNoProgressCeilingMs;

  int _playDebugSession = 0;
  bool _loggedDurationUnavailableForSong = false;
  /// 元数据时长与实时流上报时长明显不符的留痕标记（每首只打一次，避免刷屏）。
  bool _loggedDurationMismatchForSong = false;
  Timer? _fadeTimer;
  Completer<void>? _fadeCompleter;
  Timer? _volumePersistTimer;

  // ── 逐 run 生命周期（ADR-2 阶段 3c：同步通知基类 → Notifier）──────────
  // `Notifier` 没有 `同步通知基类.dispose()` / `mounted`，且 `ref.invalidate`
  // 复用同一实例重跑 build()，所以这里自持一套等价设施：
  //  · `_mounted`：build() 置真、onDispose 置假（上一轮 build 注册的 dispose
  //    监听会在重跑前被 riverpod 调用）。置假期间读写 state 一律抛 —— 对齐旧
  //    同步通知基类 的「used after dispose」，既有测试断言了这条。
  //  · `_runGeneration`：build() 每轮自增，异步任务捕获后醒来判活；
  //  · `_playerSubscriptions`：旧 run 挂在 just_audio 上的流订阅，拆卸时必须
  //    显式 cancel，否则其残余事件会写进新 run 的 state。
  bool _mounted = false;

  /// 是否正处在「逐 run 拆卸」回调的执行中（onDispose 回调已进入、`_mounted`
  /// 尚未置假的那个窗口）。
  ///
  /// 为什么需要它（实测：invalidate 直接炸）：`ref.invalidate` 走
  /// `ProviderElementBase.invalidateSelf()`，它**先把** `_mustRecomputeState`
  /// 置真、**再**调 `runOnDispose()` 遍历 onDispose 监听表。而
  /// `Notifier.state` 的读值实现是 `_element.flush()`，一旦 `_mustRecomputeState`
  /// 为真就会**就地重跑 build()** —— 新一轮 build 注册的 onDispose 回调会插进
  /// 「正在被 forEach 的监听表」，抛 `Concurrent modification during iteration`
  /// （拆卸回调里那次退出落盘要读 state，必然踩中）。所以拆卸期一律改读
  /// [_stateMirror]，不触达元素：既躲开 flush 重入，也与旧 `同步通知基类`
  /// 拆卸期读自身 `_state` 的行为一致（旧模型状态存在 notifier 自己身上，读值
  /// 不碰任何容器设施）。
  bool _tearingDown = false;

  /// 最近一次状态的镜像：由 [build] 的初值、[state] setter 的每次赋值同步维护。
  ///
  /// 只在拆卸期作为读值来源（见 [_tearingDown]）；正常运行时 `state` 读写仍走
  /// riverpod 元素，镜像只是同值副本，不参与任何业务判定。
  PlayerState? _stateMirror;

  int _runGeneration = 0;
  int _initCompletedGeneration = -1;
  final List<StreamSubscription<dynamic>> _playerSubscriptions =
      <StreamSubscription<dynamic>>[];

  /// 世代判活：既要求未拆卸，也要求仍是发起时刻的那个 run。
  bool _isRunCurrent(int generation) =>
      _mounted && generation == _runGeneration;

  /// 测试观察点：逐 run 拆卸钩子被触发的次数（`ref.invalidate` 重跑 build 前
  /// 与容器销毁时各 +1）。配合 debugAudioPlayer 用来证明 invalidate 真的拆掉了
  /// 上一轮资源，而不是把旧实例原地续用。
  @visibleForTesting
  int debugRunTeardownCount = 0;

  /// 测试观察点：当前 run 的 just_audio 播放器（逐 run 重建，拆卸后为 null）。
  @visibleForTesting
  AudioPlayer? get debugAudioPlayer => _audioPlayer;

  // ── 播放会话落盘/恢复协作者（ADR-2 阶段 2b）────────────────────────────
  // 防抖 Timer、写租约、脏标记、在途写、会话代际、恢复租约与测试钩子全部
  // 收拢在协作者（player_session_persister.dart）里；宿主只在生命周期点
  // 调用：state setter、_init 恢复、_finishSessionTeardown、逐 run 拆卸、
  // persistPlaybackStateNow。
  //
  // ⚠️ 由 `late final` 改为 `late`：Notifier 复用实例重跑 build()，每轮都要换
  // 一个全新的协作者实例（旧的随 _teardownRun 被标死）。仍写 `late final` 会在
  // 第二轮赋值时抛「already assigned」。
  late PlaybackSessionPersister sessionPersister;

  /// 测试注入点转发（零逻辑门面）：既有测试族（playback_session_persist /
  /// b38a3 / session_teardown 等）对 `notifier.debugBeforePersistWrite` 的
  /// 访问面保持不变。
  @visibleForTesting
  Future<void> Function()? get debugBeforePersistWrite =>
      sessionPersister.debugBeforePersistWrite;
  @visibleForTesting
  set debugBeforePersistWrite(Future<void> Function()? value) =>
      sessionPersister.debugBeforePersistWrite = value;

  @visibleForTesting
  Future<void> Function()? get debugBeforeRestoreResume =>
      sessionPersister.debugBeforeRestoreResume;
  @visibleForTesting
  set debugBeforeRestoreResume(Future<void> Function()? value) =>
      sessionPersister.debugBeforeRestoreResume = value;

  /// 测试观察点：代际守卫拦下恢复的次数（正常恢复恒为 0）。
  @visibleForTesting
  int get debugRestoreAbortCount => sessionPersister.debugRestoreAbortCount;
  /// 测试观察点：恢复流程是否仍在进行中（含租约判定）。
  ///
  /// 恢复跑在 `_init()` 的异步尾巴上，测试要等它落地只能靠轮询；没有这个
  /// 观察点就只能靠 `Future.delayed` 猜时长 —— 那正是 flaky 的来源。
  @visibleForTesting
  bool get debugIsRestoringPlaybackSession =>
      sessionPersister.isRestoringPlaybackSession;

  /// _init 尾部播放模式与会话恢复全部落地后才置真。
  @visibleForTesting
  bool get debugIsInitialized => _initCompletedGeneration == _runGeneration;

  /// 恢复是否进行中(生产消费方:启动自动选中等待恢复落定后再切控制目标,
  /// 见 cast_peer_provider._autoSelectFirstPlaying)。
  bool get isRestoringPlaybackSession =>
      sessionPersister.isRestoringPlaybackSession;

  // 队列序列化缓存：queue 未变化时直接复用序列化结果，避免每 tick 重序列化整队。
  // 队列序列化缓存移入 _payloadEncoder(PlaybackPayloadEncoder)。
  NetworkType _lastObservedNetworkType = NetworkType.none;
  bool _retryCurrentPlaybackOnReconnect = false;
  bool _retryingCurrentPlayback = false;
  String? _pendingRetrySongId;
  bool _pendingRetryIsPreview = false;
  bool _pendingRetryAutoPlay = true;

  // ── 播放失败自动跳过 + 预探测 ──────────────────────────────────────────
  /// 无停播阈值：坏歌无限跳（每首都真试，服务端换源治愈后自动复活）；
  /// 顺序模式到队尾自然结束，循环模式由用户手动停（用户拍板，2026-09-09）。

  /// 预探测缓存：songId -> 是否可用（session 级别，重启失效）。
  /// 带上限（FIFO 逐出），防止常驻无界增长（SPEC §1.5 内存红线）。
  /// 仅用于探测去重；不再据此跳歌（旧的永久拉黑机制已删）。
  /// 预探测结论缓存(songId → 结论)。**带时间戳 + TTL**(2026-09-11):
  /// 旧实现是无时间戳的裸 bool —— 服务端判定一旦写入就永不失效,
  /// 等于把「已删除的永久拉黑」以新面目装回客户端。TTL 取 45s,
  /// 与服务端 negativeTtlSeconds 默认值一致(客户端 TTL 必须 ≤ 服务端)。
  final Map<String, ProbeCacheEntry> _probeCache = <String, ProbeCacheEntry>{};

  /// 防止并发预探测。
  bool _probing = false;

  /// 连续失败跳转计数(真正播放成功一次即清零;日志诊断用)。
  int _consecutiveFailSkips = 0;

  /// 预探测窗口大小：提前探测接下来几首。

  // ── Handlers ──────────────────────────────────────────────────────────────
  // 同 sessionPersister：逐 run 重建，故不能再是 `late final`。
  late FavoriteScrobbleHandler _favoriteHandler;

  /// 动态获取最新的 API client
  SubsonicApiClient get _apiClient => _ref.read(subsonicApiClientProvider);

  /// 动态获取最新的 MusicRepository
  MusicRepository get _musicRepository =>
      _ref.read(musicRepositoryProvider) ?? MusicRepository(_apiClient);

  // ── PlaybackSessionPersisterHost 窄接口实现（ADR-2 阶段 2b）──────────────
  // 协作者触达宿主的最小面；cast / queueOrigin 依赖在此转发，
  // 协作者库因此不需要 import cast_peer_provider / queue_origin_provider。
  @override
  PlaybackPayloadEncoder get payloadEncoder => _payloadEncoder;

  @override
  QueueOrigin? get queueOrigin => _ref.read(queueOriginProvider);

  @override
  set queueOrigin(QueueOrigin? origin) =>
      _ref.read(queueOriginProvider.notifier).state = origin;

  @override
  Future<Map<String, dynamic>?> fetchLocalQueueForRestore() =>
      _ref.read(castPeerControllerProvider.notifier).fetchLocalQueueForRestore();

  @override
  Future<void> syncLocalQueueNow() =>
      _ref.read(castPeerControllerProvider.notifier).syncLocalQueueNow();

  Future<void> _applyPendingSeekIfNeeded(); // ignore: unused_element, unused_element_parameter
  String _buildStreamUrlOrThrow( String songId, { required int session, required String source, int? maxBitRate, String? format, int? timeOffset, }); // ignore: unused_element, unused_element_parameter
  void _cancelFade(); // ignore: unused_element, unused_element_parameter
  void _clearForcedNext(); // ignore: unused_element, unused_element_parameter
  void _clearPendingSeek(); // ignore: unused_element, unused_element_parameter
  void _clearStreamContext(); // ignore: unused_element, unused_element_parameter
  int? _consumePrecomputedUpcomingIndex(); // ignore: unused_element, unused_element_parameter
  ShuffleHistoryEntry? _currentShuffleEntry({ required List<Song> queue, required Song? song, required int index, }); // ignore: unused_element, unused_element_parameter
  Future<void> _enrichSongMetadata(String songId, int session); // ignore: unused_element, unused_element_parameter
  Future<ServerAddress?> _ensureActiveAddressForPlayback({ required int session, required String reason, bool logFailure = true, }); // ignore: unused_element, unused_element_parameter
  void _fadeIn(); // ignore: unused_element, unused_element_parameter
  Future<void> _fadeOut(int session); // ignore: unused_element, unused_element_parameter
  int? _getQueuePreviousIndex(); // ignore: unused_element, unused_element_parameter
  int? _getRandomIndexExcludingCurrent({bool allowRoundReset = true}); // ignore: unused_element, unused_element_parameter
  void _invalidateLoadedSource({required String reason}); // ignore: unused_element, unused_element_parameter
  void _invalidateSeekRequests(); // ignore: unused_element, unused_element_parameter
  bool _isPlaybackContextCurrent({ required int session, required String songId, }); // ignore: unused_element, unused_element_parameter
  bool _isSameQueueBySongId(List<Song> currentQueue, List<Song> nextQueue); // ignore: unused_element, unused_element_parameter
  bool _isSeekRequestCurrent({ required int seekGeneration, required int playbackSession, required String songId, }); // ignore: unused_element, unused_element_parameter
  Duration _logicalPlayerPosition(Duration sourcePosition); // ignore: unused_element, unused_element_parameter
  String? _needsTranscoding(String? suffix); // ignore: unused_element, unused_element_parameter
  int _normalizeBitRateKbps(int? bitRate); // ignore: unused_element, unused_element_parameter
  Duration _normalizeSeekPosition(Duration position); // ignore: unused_element, unused_element_parameter
  int _parseBitRateFromText(String? text); // ignore: unused_element, unused_element_parameter
  Future<void> _probeUpcoming(); // ignore: unused_element, unused_element_parameter
  void _maybeProbeNearEnd(); // ignore: unused_element
  bool _probeFresh(String songId); // ignore: unused_element, unused_element_parameter
  bool _probeNeedsRefresh(String songId); // ignore: unused_element, unused_element_parameter
  int _skipKnownUnplayable(int startIndex); // ignore: unused_element, unused_element_parameter
  bool _isKnownUnplayable(String songId); // ignore: unused_element, unused_element_parameter
  Future<bool> _refreshServerShuffleSeq({bool reshuffle = false}); // ignore: unused_element, unused_element_parameter
  Future<int?> _pickServerShuffleNext(); // ignore: unused_element, unused_element_parameter
  List<int>? get _srvShuffleOrder; // ignore: unused_element
  int get _srvShufflePos; // ignore: unused_element
  void _releaseSeekAnchor(int seekGeneration); // ignore: unused_element, unused_element_parameter
  Future<bool> _replaceLoadedSource({ required String songId, required String label, required bool Function() ownsSource, required Future<void> Function(AudioPlayer player) setSource, }); // ignore: unused_element, unused_element_parameter
  void _resetShuffleHistory();
  int _resolveCurrentBitRateKbps({ required Song song, required AudioQualityLevel quality, required PlaybackSource source, int? maxBitRate, }); // ignore: unused_element, unused_element_parameter
  int? _resolveForcedNextIndex(); // ignore: unused_element, unused_element_parameter
  Song? _resolveUpcomingSongForCache(); // ignore: unused_element, unused_element_parameter
  void _schedulePendingSeekIfReady(); // ignore: unused_element, unused_element_parameter
  void _scheduleSongRemoteRefresh(Song song, int session); // ignore: unused_element, unused_element_parameter
  Future<void> _seekWithFallback( Duration target, { required String songId, required bool Function() isCurrentSeek, required bool Function() ownsSource, }); // ignore: unused_element, unused_element_parameter
  void _setSourcePositionOffset(Duration offset); // ignore: unused_element, unused_element_parameter
  void _setStreamContext({ required String songId, required String? format, required int? maxBitRate, required bool seekByReloadStream, Duration sourcePositionOffset = Duration.zero, }); // ignore: unused_element, unused_element_parameter
  bool _shouldPreserveSeekPosition(); // ignore: unused_element, unused_element_parameter

  // 位置轮询驱动入口（ADR-2 阶段 2b-2）：实现在 _PlayerNotifierImpl 的
  // PlaybackPositionPollingDriver mixin 上，此处抽象声明供 abstract 基类内
  // 的调用点（_init / playSong / 预览起播 / dispose）可见。
  void startPositionPolling(AudioPlayer player);
  void resetPositionTracking(Duration lastPolledPosition);
  void stopPositionPolling();
  Duration _sourceSeekPosition(Duration logicalPosition); // ignore: unused_element, unused_element_parameter
  ServerAddress? _syncImmediateActiveAddress({ required int session, required String reason, }); // ignore: unused_element, unused_element_parameter
  void _syncShuffleHistoryBeforeSongChange({ required Song nextSong, required List<Song> nextQueue, required int nextIndex, required bool recordHistory, required bool clearForwardHistory, }); // ignore: unused_element, unused_element_parameter
  void _syncShuffleHistoryState(); // ignore: unused_element, unused_element_parameter
  int? _takeLastValidBackHistoryIndex(); // ignore: unused_element, unused_element_parameter
  int? _takeLastValidForwardHistoryIndex(); // ignore: unused_element, unused_element_parameter

  // 构造函数已随迁移移除：`NotifierProvider` 收的是零参工厂
  // `_PlayerNotifierImpl.new`，逐 run 的初始化全部下沉到 build()（见文件末尾
  // 「生命周期」一节）。旧模型的构造期副作用（建协作者、订阅连接、_init）在
  // Notifier 里必须跟着 build() 走，否则 invalidate 后不会被重跑。

  /// 服务端能力(P2-3):当前库的服务端是否全通道管道化。
  ///
  /// MusicFlow ≥ 3.0.47 的一切 HTTP 流都是实时流 → seek 必须走 timeOffset 重拉;
  /// 老版本/非 MusicFlow 服务端/版本未知 → false,沿用旧格式码率判定(不劣化)。
  ///
  /// 定义在 [PlayerNotifier] 而不是某个 Internals mixin:mixin 成员只对**混入
  /// 它的类**可见,而本方法同时被基类自身与 `mixin ... on PlayerNotifier` 里的
  /// 代码调用(起流 / 转码重试 / 元数据补齐后重判三条路径)。挂在基类才是三者
  /// 共同可见的最小面 —— 放 mixin 里会因 PlayerNotifier 未 with 该 mixin 而报
  /// undefined_method。
  bool _serverPipelinedHttp() {
    final lib = _ref.read(activeLibraryProvider);
    final type = lib?.serverType?.trim().toLowerCase();
    final version = lib?.serverVersion;
    // 明确识别出非 MusicFlow(Navidrome 等)→ false,沿用旧格式/码率判定。
    // 用前缀判定而非等值:服务端自报 'MusicFlow'/'musicflow'/'musicflow-web'
    // 都算本服务端 —— 等值一旦不匹配就会把管道化判死(拖动退化成源内 seek)。
    if (type != null &&
        type.isNotEmpty &&
        !type.startsWith(kMusicFlowServerTypePrefix)) {
      return false;
    }
    // ★★ 2026-09-23 真机事故:这里原来还串了一道 `serverVersion` 版本门控
    //   (≥3.0.47 才算管道化)。但 serverType/serverVersion 是**登录时写一次**
    //   的静态快照,服务端升级到管道化版本之后,老库记的仍是登录当年的旧号
    //   → 判定恒 false → `_seekByReloadStream` 永远为假 → Android 上
    //   「拖/点进度条一律从头播放」(Windows 因 libmpv 自身能处理 HTTP 流
    //   seek 而不显形)。现场:服务端 `/rest/ping` 实报 4.0.14,手机侧仍走裸
    //   seek。版本门控已整体退役(见 serverPipesAllHttpStreams):只要不是
    //   明确的他家服务端,一律按管道化处理,不再看那个不可信的版本快照。
    return serverPipesAllHttpStreams(
      serverType: type,
      serverVersion: version,
    );
  }

  /// 服务端能力摘要(纯日志):seek 为何这么判定,一条日志即可定位。
  /// 打印的是**库里的登录快照** —— 若它比服务端 `/rest/ping` 实报的版本落后,
  /// 说明该库记录需要刷新(这正是 2026-09-23 事故的形态)。
  String _serverCapabilitySummary() {
    final lib = _ref.read(activeLibraryProvider);
    return 'libType=${lib?.serverType ?? "-"} '
        'libVer=${lib?.serverVersion ?? "-"}';
  }

  /// 旧模型 `同步通知基类.mounted` 的等价物：`_mounted` 由 build() 置真、
  /// 由 ref.onDispose 置假。`PlaybackSessionPersisterHost` /
  /// `PlaybackPositionPollingHost` 两个窄接口都靠它判活（协作者据此停止调度
  /// 新的落盘 / 轮询 tick）。
  @override
  bool get mounted => _mounted;

  /// Notifier 会复用实例重跑 build()，于是**没有** 同步通知基类 那种「dispose
  /// 后 state 直接失效」的保护：拆卸后 `super.state` 仍返回上一轮的残留值。
  /// 这里把失效语义补回来 —— 拆卸后（onDispose 已跑）读写 state 一律抛，与旧
  /// 同步通知基类 行为一致。不补的话，上一轮漏网的异步回调会静默写进新 run
  /// 的 state；且既有测试（player_provider_playback_cov_test）断言「容器销毁后
  /// 读 state 必须抛」。
  @override
  PlayerState get state {
    // 拆卸期优先走镜像：此刻元素的 `_mustRecomputeState` 已为真，`super.state`
    // 会 flush 并**就地重跑 build()**，新注册的 onDispose 会插进正被 forEach
    // 的监听表 → `Concurrent modification during iteration`。详见 [_tearingDown]。
    if (_tearingDown) return _stateMirror!;
    if (!_mounted) {
      throw StateError('Tried to use $runtimeType after dispose was called.');
    }
    return super.state;
  }

  @override
  set state(PlayerState value) {
    if (!_mounted) {
      throw StateError('Tried to use $runtimeType after dispose was called.');
    }
    // 镜像先行：无论走不走元素，退出落盘（拆卸期读镜像）都必须拿到最新值。
    _stateMirror = value;
    // 拆卸期不写元素也不排落盘：元素已在失效/重建路径上，写入会被丢弃，
    // 而 schedulePersist 会留下一颗拆卸流程刚 cancel 掉的防抖 Timer。
    // 退出落盘由 _teardownRun 自己发起一次，不需要这里的防抖。
    if (_tearingDown) return;
    super.state = value;
    sessionPersister.schedulePersist();
  }

  /// 统一登记一条逐 run 的 just_audio 流订阅，`_teardownRun` 会显式 cancel。
  ///
  /// 为什么不只靠「旧 player.dispose() 会自动关闭订阅」：just_audio 的 dispose
  /// 是异步的，且它自己会补发一次 `playing=false`；只靠 dispose + mounted 守卫，
  /// 拆卸那一瞬的残余事件仍会写进 state。显式 cancel 才能保证拆卸即断流。
  void _listenPlayer<T>(Stream<T> stream, void Function(T value) onData) {
    _playerSubscriptions.add(stream.listen(onData));
  }

  /// 初始化播放器（逐 run）。
  ///
  /// [generation] 是 build() 发出的世代令牌：每个 await 回来先判活，一旦过期
  /// （中途发生过 ref.invalidate）就把本轮**刚建出来的**资源就地收掉再早退。
  /// 不判活会怎样：旧 run 的延后段会把局部新建的 handler / player 写进共享字段，
  /// 直接顶掉新 run 刚装好的实例；旧模型靠「整体换实例」天然免疫，Notifier 复用
  /// 实例之后这条保护就没了 —— 这正是上次回滚那个坑。
  Future<void> _init(int generation) async {
    AudioPlayer player;

    // 初始化 AudioService（仅在移动平台，桌面端不支持且可能干扰播放）
    try {
      if (_isDesktopPlatform) throw UnsupportedError('Desktop platform');
      // 先落局部变量：过期 run 不允许把 handler 写进共享字段。
      final handler = await initAudioService();
      if (!_isRunCurrent(generation)) {
        await handler.stop();
        return;
      }
      _audioHandler = handler;
      player = handler.audioPlayer;
      Logger.info('AudioService initialized');

      // 设置通知栏按钮回调
      _audioHandler?.onSkipToNext = () {
        next();
      };
      _audioHandler?.onSkipToPrevious = () {
        previous();
      };
      _audioHandler?.onSeek = seek;
      // 通知栏/锁屏的播放键绕开本 notifier 直接驱动 just_audio，必须让它
      // 先问一句「现在还有歌吗」—— 否则清空会话后仍能从系统播控中心出声。
      _audioHandler?.canPlay = () => state.currentSong != null;
      // 通知栏心形按钮：只做转发，业务判定统一走 toggleSongFavorite
      // （它负责服务端落库、队列与当前曲的就地更新、收藏类 provider 失效）。
      _audioHandler?.onToggleFavorite = () {
        final currentSong = state.currentSong;
        if (currentSong == null) return Future<bool?>.value(null);
        return toggleSongFavorite(currentSong);
      };
      // 通知栏 = 首页的第二个渲染面：显示并控制**用户当前选中的设备**。
      // 判据与 effective 层完全一致（链路 B 直投选中 > 链路 A 投屏选中 > 本机），
      // 只看「选择」不看「谁在出声」—— 设备缓冲/暂停/离线都不改变控制目标。
      _audioHandler?.isRemoteTarget = _isRemoteControlTarget;
      _audioHandler?.onRemotePlay = _remoteResume;
      _audioHandler?.onRemotePause = _remotePause;
      _audioHandler?.onRemoteSkipToNext = _remoteNext;
      _audioHandler?.onRemoteSkipToPrevious = _remotePrevious;
      _audioHandler?.onRemoteSeek = _remoteSeek;
    } catch (e) {
      Logger.warn('AudioService not available: $e');
      // 缓冲标定取全 App 单一常量源（原两份复制粘贴，2026-10-13 合并，防漂移）。
      player = AudioPlayer(
        audioLoadConfiguration: kAudioLoadConfiguration,
      );
    }

    // 过期 run 建出来的 player 必须就地收掉，否则它会一直悬着：既没人用，
    // 也不会出现在任何一轮 ref.onDispose 的拆卸清单里。
    if (!_isRunCurrent(generation)) {
      await player.dispose();
      return;
    }
    _audioPlayer = player;

    // Windows SMTC：桌面端不走 audio_service，用 smtc_windows 独立桥接
    // 系统音量浮层/锁屏媒体卡片（显示正在播放 + 上一首/暂停/下一首可控）。
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      final smtc = SmtcService();
      unawaited(smtc.init());
      smtc.onNext = () => next();
      smtc.onPrevious = () => previous();
      smtc.onPlayPause = (resume) {
        if (resume) {
          play();
        } else {
          pause();
        }
      };
      _smtc = smtc;
    }

    await _wirePlayer(player, generation);
  }


  /// player 接线（音量/倍速/模式恢复 + 全部流监听 + 位置轮询启动）。
  ///
  /// 从 [_init] 抽出，供原生引擎死锁重建时复用同一套订阅与恢复逻辑，
  /// 避免两份接线漂移；[restoreSession] 仅首次初始化为真。
  Future<void> _wirePlayer(
    AudioPlayer player,
    int generation, {
    bool restoreSession = true,
  }) async {
    // 优先恢复本机音量：桌面端 SharedPreferences 读取极快，player 一就绪就
    // 落库并写入 real 引擎。放在最前，避免后续模式/会话恢复失败时音量恢复被
    // 跳过（否则每次重开都停在默认值、观感上"回到 100%"）。也保证任何播放
    // 源就绪前，real 引擎音量已是用户上次设置。
    await _restorePlayerVolume();
    // 学习音频倍速同理：与音量一起在任何音源就绪前恢复成用户上次选择。
    await _restorePlaybackSpeed();
    // 中途被 ref.invalidate 作废：本轮 player 可能已被新 run 顶掉，自己收掉，
    // 免得留下一只没人管的 AudioPlayer（旧模型整体换实例，不存在悬空资源）。
    if (!_isRunCurrent(generation)) {
      if (_audioPlayer == player) _audioPlayer = null;
      await player.dispose();
      return;
    }

    // 监听播放状态
    _listenPlayer(player.playingStream, (isPlaying) {
      // 先判活再读 state：拆卸之后仍会有残余事件到达（just_audio 的 dispose
      // 自己就会异步补发一次 playing=false），而下面的日志要读 state.currentSong
      // —— 不拦会抛「used after dispose」。这里判活用**世代令牌**而非 mounted：
      // Notifier 复用实例，invalidate 重跑 build 后 mounted 会重新为真，只有
      // 世代令牌挡得住上一轮的残余事件。与 loopModeStream /
      // shuffleModeEnabledStream 两个监听同一姿势。
      if (!_isRunCurrent(generation)) return;
      _playDbg(
        'playingStream playing=$isPlaying '
        'processing=${player.processingState.name} '
        'sourcePosition=${player.position} '
        'position=${_logicalPlayerPosition(player.position)} '
        'sourceBuffered=${player.bufferedPosition} '
        'buffered=${_logicalPlayerPosition(player.bufferedPosition)} '
        'song=${state.currentSong?.id}',
      );
      state = state.copyWith(isPlaying: isPlaying);
      _syncSmtc();
    });

    // 监听播放进度
    _listenPlayer(player.positionStream, (position) {
      if (!_isRunCurrent(generation)) return;

      // 空会话守卫：清空队列后 just_audio 仍持有**已加载的源**（它没有公开的
      // 卸源 API，stop() 不卸载），其 position/duration 会继续 emit。不拦就会
      // 把刚清掉的进度写回来 —— 迷你条上出现「显示未在播放、进度环却停在
      // 销毁那一刻」的幽灵。约定同 startPositionPolling 的同类守卫。
      if (state.currentSong == null) return;

      // A queued seek is the user's latest intent. While the next source is
      // still loading, just_audio may continue to report the previous source
      // position; do not let that stale value make the scrubber jump back.
      if (_shouldPreserveSeekPosition()) {
        return;
      }

      final logicalPosition = _logicalPlayerPosition(position);

      // [D-053] 原 ignorePositionWhileSynthetic 块已随合成进度兜底一并删除
      // （2026-10-07 用户拍板：合成进度回退功能不要）。

      // 进度更新节流 ≥250ms(与投屏 tick 对齐):positionStream(~200ms)
      // 高频 tick 只写回明显前进的位置,避免驱动整页高频重建(SEC §8.2)。
      // 后退(换歌/seek 回退)必须立即写回,保证进度回跳及时。
      final lastWrittenPosition = state.position;
      if ((logicalPosition - lastWrittenPosition) >=
              const Duration(milliseconds: 250) ||
          logicalPosition < lastWrittenPosition) {
        state = state.copyWith(position: logicalPosition);
      }
      // 临近结束补探一次:探测结论 TTL 只有 45s,只在切歌瞬间探一次的话,
      // 正常听完一首(3~5min)判定早已过期 → 死链预跳失效。见 §8.3 时效修复。
      _maybeProbeNearEnd();
    });
    startPositionPolling(player);

    // 监听缓冲进度
    _listenPlayer(player.bufferedPositionStream, (buffered) {
      if (_isRunCurrent(generation)) {
        // 空会话守卫：同 positionStream —— 已加载源的缓冲进度不该写进空会话。
        if (state.currentSong == null) return;
        if (_shouldPreserveSeekPosition()) return;
        state = state.copyWith(
          bufferedPosition: _logicalPlayerPosition(buffered),
        );
      }
    });
    // 监听总时长
    _listenPlayer(player.durationStream, (duration) {
      if (_isRunCurrent(generation)) {
        // 空会话守卫：已加载源的时长会把 duration 顶回老歌长度，
        // 让「未在播放」的占位态还画出一段完整时长条。
        if (state.currentSong == null) return;
        if (duration != null && duration > Duration.zero) {
          if (_shouldPreserveSeekPosition() && _seekByReloadStream) {
            _playDbg(
              'durationStream ignored during reload seek duration=$duration '
              'song=${state.currentSong?.id}',
            );
            return;
          }
          // A timeOffset stream may expose either the remaining duration or
          // the original X-Content-Duration. The song timeline is already
          // known, so do not replace it with a source-relative duration.
          if (_sourcePositionOffset > Duration.zero &&
              state.duration > Duration.zero) {
            _loggedDurationUnavailableForSong = false;
            _playDbg(
              'durationStream kept logical duration=${state.duration} '
              'sourceDuration=$duration offset=$_sourcePositionOffset '
              'song=${state.currentSong?.id}',
            );
            return;
          }
          // ★ 元数据时长已知 → 它是权威值，实时流的渐进上报一律不覆盖。
          //   现场(Windows/Android)：管道流刚起播时 durationStream 会从 1s、2s…
          //   一路爬到真实时长，直接采纳会把「总时长」先显示成正确值、再被拽回
          //   0→…→真值抖动；更糟的是 seek 目标会被 normalizeSeekPosition 按这
          //   个偏小的 duration 截断 —— 用户拖到 3 分钟却被裁成几秒，观感就是
          //   「点了/拖了都是从开头播放同一首」。
          final metaDuration = Duration(
            seconds: state.currentSong?.duration ?? 0,
          );
          if (metaDuration > Duration.zero) {
            final authoritative = authoritativeDuration(
              streamDuration: duration,
              metadataDuration: metaDuration,
            );
            if (state.duration != authoritative) {
              state = state.copyWith(duration: authoritative);
            }
            if ((duration - metaDuration).abs() > const Duration(seconds: 3) &&
                !_loggedDurationMismatchForSong) {
              _loggedDurationMismatchForSong = true;
              _playDbg(
                'durationStream mismatch metadata=$metaDuration '
                'sourceDuration=$duration song=${state.currentSong?.id} '
                '(keeping metadata duration)',
              );
            }
            _loggedDurationUnavailableForSong = false;
            return;
          }

          // 元数据缺失时才用流的时长（更准确）
          state = state.copyWith(
            duration: _sourcePositionOffset > Duration.zero
                ? duration + _sourcePositionOffset
                : duration,
          );
          _loggedDurationUnavailableForSong = false;
          _playDbg(
            'durationStream duration=$duration song=${state.currentSong?.id}',
          );
        } else {
          if (!_loggedDurationUnavailableForSong && state.currentSong != null) {
            _loggedDurationUnavailableForSong = true;
            _playDbg(
              'durationStream unavailable duration=$duration '
              'song=${state.currentSong?.id}',
            );
          }
        }
      }
      // 如果 duration 为 null 或 0，保持使用歌曲元数据的时长
    });

    // 监听播放完成
    _listenPlayer(player.playerStateStream, (playerState) {
      // 同 playingStream：拆卸后的残余事件会读 state，必须先判活（世代令牌）。
      if (!_isRunCurrent(generation)) return;
      if (state.processingState != playerState.processingState) {
        state = state.copyWith(processingState: playerState.processingState);
      }
      if (_lastProcessingStateForDebug != playerState.processingState) {
        _lastProcessingStateForDebug = playerState.processingState;
        _seekDbg(
          'playerState=${playerState.processingState.name} '
          'playing=${playerState.playing} '
          'sourcePosition=${player.position} '
          'position=${_logicalPlayerPosition(player.position)} '
          'sourceBuffered=${player.bufferedPosition} '
          'buffered=${_logicalPlayerPosition(player.bufferedPosition)} '
          'duration=${player.duration} '
          'sourceOffset=$_sourcePositionOffset '
          'pending=$_pendingSeekPosition '
          'pendingSong=$_pendingSeekSongId '
          'currentSong=${state.currentSong?.id}',
        );
      }
      if (playerState.processingState == ProcessingState.ready ||
          playerState.processingState == ProcessingState.completed) {
        // 播放源就绪时把音量重写成用户设置值：Windows 的播放引擎在载入新源
        // 后可能把音量重置为 1.0，这里再压回上次保存的音量，确保重启后实际
        // 读音与 UI 都是保存值，而不是被顶回 100%。
        _audioPlayer?.setVolume(state.volume);
        // 播放源就绪时同样重放一次倍速：Android/Windows 的播放引擎载入新源后
        // 可能把速度重置为 1.0（与音量同一类回归），这里再压回用户选择值。
        unawaited(_applyEffectivePlaybackSpeed());
        unawaited(_applyPendingSeekIfNeeded());
      }

      if (playerState.processingState != ProcessingState.completed) {
        _isHandlingCompletion = false;
        _completionHandlingSongId = null;
      }

      if (_isRunCurrent(generation) &&
          playerState.processingState == ProcessingState.completed) {
        final completedSongId = state.currentSong?.id;
        final shouldHandle =
            completedSongId != null &&
            (!_isHandlingCompletion ||
                _completionHandlingSongId != completedSongId);
        if (shouldHandle) {
          _isHandlingCompletion = true;
          _completionHandlingSongId = completedSongId;
          _seekDbg(
            'completed detected song=$completedSongId '
            'loop=${state.loopMode.name} shuffle=${state.shuffleEnabled} '
            'index=${state.currentIndex}/${state.queue.length - 1} '
            'hasNext=${state.hasNext}',
          );
          unawaited(_onSongCompleted(completedSongId));
        }
      }
    });

    // 监听循环模式
    _listenPlayer(player.loopModeStream, (loopMode) {
      if (_isRunCurrent(generation)) state = state.copyWith(loopMode: loopMode);
    });

    // 监听随机模式
    _listenPlayer(player.shuffleModeEnabledStream, (enabled) {
      // 世代判活：旧 run 的残余事件不许改写新 run 的随机模式 / 历史。
      if (!_isRunCurrent(generation)) return;
      if (!enabled) {
        _resetShuffleHistory();
      }
      state = state.copyWith(
        shuffleEnabled: enabled,
        shuffleHistoryCount: enabled ? state.shuffleHistoryCount : 0,
      );
    });

    await _restorePlaybackMode();
    // 最后一个 await 出来再判一次：中途作废就自行收掉本轮 player，避免悬空。
    if (!_isRunCurrent(generation)) {
      if (_audioPlayer == player) _audioPlayer = null;
      await player.dispose();
      return;
    }
    if (restoreSession) {
      await sessionPersister.restorePlaybackSession();
    }
    if (_isRunCurrent(generation)) {
      _initCompletedGeneration = generation;
    }
  }

  void _initConnectivityRetryHandling(int generation) {
    final connectivityMonitor = _ref.read(connectivityMonitorProvider);
    _lastObservedNetworkType = connectivityMonitor.currentNetworkType;
    _networkTypeSubscription?.cancel();
    _networkTypeSubscription = connectivityMonitor.networkTypeStream.listen(
      (networkType) {
        // 世代判活：旧 run 残留的网络变化事件不许驱动新 run 的重试流程。
        // 订阅虽已在 _teardownRun 里 cancel，但「已 cancel」与「已入队待派发
        // 的事件」之间存在竞态窗口，这里再兜一道，否则旧 run 会拿新 run 的
        // 状态去触发一次多余的重试（旧模型靠换实例天然免疫）。
        if (!_isRunCurrent(generation)) return;
        final previousType = _lastObservedNetworkType;
        _lastObservedNetworkType = networkType;
        if (networkType == NetworkType.none || previousType == networkType) {
          return;
        }
        unawaited(
          _retryCurrentPlaybackIfNeeded(
            networkType: networkType,
            previousType: previousType,
          ),
        );
      },
      onError: (Object error, StackTrace stackTrace) {
        Logger.warnWithTag(
          _playerLogTag,
          'connectivity retry listener error',
          error,
        );
      },
    );
  }

  void _scheduleCurrentPlaybackRetry({
    required Song song,
    required bool isPreview,
    required bool autoPlay,
  }) {
    _retryCurrentPlaybackOnReconnect = true;
    _pendingRetrySongId = song.id;
    _pendingRetryIsPreview = isPreview;
    _pendingRetryAutoPlay = autoPlay;
    _playDbg(
      'schedule reconnect retry song=${song.id} preview=$isPreview '
      'autoPlay=$autoPlay network=$_lastObservedNetworkType',
    );
  }

  void _clearCurrentPlaybackRetry({
    String? reason,
    bool preserveRetrying = false,
  }) {
    final hadRetryState =
        _retryCurrentPlaybackOnReconnect ||
        _retryingCurrentPlayback ||
        _pendingRetrySongId != null;
    if (hadRetryState && reason != null) {
      _playDbg(
        'clear reconnect retry reason=$reason '
        'song=$_pendingRetrySongId retrying=$_retryingCurrentPlayback',
      );
    }
    _retryCurrentPlaybackOnReconnect = false;
    _pendingRetrySongId = null;
    _pendingRetryIsPreview = false;
    _pendingRetryAutoPlay = true;
    if (!preserveRetrying) {
      _retryingCurrentPlayback = false;
    }
  }

  Future<void> _retryCurrentPlaybackIfNeeded({
    required NetworkType networkType,
    required NetworkType previousType,
  }) async {
    if (!_retryCurrentPlaybackOnReconnect || _retryingCurrentPlayback) {
      return;
    }

    final song = state.currentSong;
    if (song == null) {
      _clearCurrentPlaybackRetry(reason: 'no_current_song');
      return;
    }

    if (_pendingRetrySongId != null && song.id != _pendingRetrySongId) {
      _clearCurrentPlaybackRetry(reason: 'current_song_changed');
      return;
    }

    _retryingCurrentPlayback = true;
    final retryAutoPlay = _pendingRetryAutoPlay;
    final retryPreview = _pendingRetryIsPreview || song.isPreview;
    _playDbg(
      'retry current playback on connectivity change '
      '$previousType->$networkType song=${song.id} preview=$retryPreview',
    );

    try {
      final retryQueue = state.queue.isEmpty ? [song] : state.queue;
      var retryIndex = state.currentIndex;
      final currentIndexMatchesSong =
          retryIndex >= 0 &&
          retryIndex < retryQueue.length &&
          retryQueue[retryIndex].id == song.id;
      if (!currentIndexMatchesSong) {
        final matchedIndex = retryQueue.indexWhere(
          (item) => item.id == song.id,
        );
        retryIndex = matchedIndex >= 0 ? matchedIndex : 0;
      }

      await playSong(
        song,
        queue: retryQueue,
        index: retryIndex,
        autoPlay: retryAutoPlay,
      );
    } catch (e) {
      Logger.warnWithTag(
        _playerLogTag,
        'reconnect retry failed for current playback',
        e,
      );
    } finally {
      _retryingCurrentPlayback = false;
    }
  }

  /// 播放单曲
  @override
  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    int? index,
    bool recordShuffleHistory = false,
    bool clearShuffleForwardHistory = false,
    bool autoPlay = true,
    /// 本机会话恢复专用:!autoPlay 时只暂停本地播放器，不把 pause 转发给
    /// audioHandler（否则会经 onRemotePause 误暂停已选中的远端 M6）。
    bool suppressRemotePause = false,
    /// 会话恢复用:起播前应处于的进度。非空时写入 state.position(界面立即
    /// 显示恢复进度)并挂 pendingSeek,音源就绪后由既有 pendingSeek 管线
    /// 自动 seek 到位 —— 恢复路径不再 await 加载,见
    /// _restorePlaybackSession。
    Duration? initialPosition,
  }) async {
    final playQueue = queue ?? [song];
    final playIndex = index ?? 0;
    _syncShuffleHistoryBeforeSongChange(
      nextSong: song,
      nextQueue: playQueue,
      nextIndex: playIndex,
      recordHistory: recordShuffleHistory,
      clearForwardHistory: clearShuffleForwardHistory,
    );

    // 记录「期望自动播放」意图：看门狗据此在源加载挂起(play() 未执行、
    // playing=false)时也能识别并重载，覆盖 0 秒卡死场景。意图的作废由
    // _replaceLoadedSource 在"最新加载被废弃"时负责（防意图烂掉导致
    // 看门狗复活从未起播的会话）。
    _expectingAutoplay = autoPlay;
    _restoreSuppressRemotePause = suppressRemotePause;

    if (song.isPreview) {
      await _playPreviewSongInternal(
        song,
        queue: playQueue,
        index: playIndex,
        autoPlay: autoPlay,
      );
      return;
    }

    final debugSession = ++_playDebugSession;
    _transportRequestGeneration += 1;
    bool isCurrentSession() =>
        _isPlaybackContextCurrent(session: debugSession, songId: song.id);
    _clearCurrentPlaybackRetry(
      reason: 'play_song_started',
      preserveRetrying: _retryingCurrentPlayback,
    );
    try {
      _seekDbg(
        'playSong start song=${song.id} title="${song.title}" '
        'suffix=${song.suffix} duration=${song.duration}s '
        'queue=${playQueue.length} index=$playIndex autoPlay=$autoPlay',
      );
      _playDbg(
        'sid=$debugSession playSong enter song=${song.id} '
        'suffix=${song.suffix} durationSec=${song.duration} '
        'queue=${playQueue.length} index=$playIndex',
      );

      // 淡出当前歌曲（如果启用了淡入淡出）
      await _fadeOut(debugSession);
      if (_playDebugSession != debugSession) return;
      if (!autoPlay) {
        _cancelFade();
        await _audioPlayer?.pause();
        // 恢复路径只暂停本机；转给 audioHandler.pause() 会走 onRemotePause，
        // 在已自动选中 M6 时把本机恢复暂停误下发成远端暂停。
        if (!suppressRemotePause) await _audioHandler?.pause();
        if (_playDebugSession != debugSession) return;
      }

      _clearForcedNext();
      _isHandlingCompletion = false;
      _completionHandlingSongId = null;
      if (initialPosition != null && initialPosition > Duration.zero) {
        // 恢复路径:不清 pendingSeek,而是挂上恢复进度,等源就绪后由
        // _applyPendingSeekIfNeeded(playSong 源就绪分支已 await 它)落位。
        _pendingSeekPosition = initialPosition;
        _pendingSeekSongId = song.id;
      } else {
        _clearPendingSeek();
      }
      _currentStreamUrl = null;
      _invalidateLoadedSource(reason: 'play_song_started');
      _invalidateSeekRequests();
      _clearStreamContext();
      resetPositionTracking(initialPosition ?? Duration.zero);
      _loggedDurationUnavailableForSong = false;
      _loggedDurationMismatchForSong = false;

      // 如果歌曲有时长信息，先预设 duration（转码流可能无法获取时长）
      final initialDuration = song.duration != null
          ? Duration(seconds: song.duration!)
          : Duration.zero;

      state = state.copyWith(
        currentSong: song,
        queue: playQueue,
        currentIndex: playIndex,
        position: initialPosition ?? Duration.zero,
        duration: initialDuration, // 使用歌曲元数据的时长
        currentBitRateKbps: 0,
      );

      // 换队列/换歌即触发预探测（非阻塞）：尽早标记后续坏源歌曲。
      // 即使当前首曲播放失败、未走到"播放成功"的预探测点，
      // 也能提前把接下来几首的坏源标记为跳过（覆盖所有播放链路的兜底）。
      unawaited(_probeUpcoming());

      // 更新通知栏媒体信息
      _updateMediaItem(song);
      _scheduleSongRemoteRefresh(song, debugSession);

      // ---- 离线回退：网络断开或后端不可达时，若本地缓存命中则播放缓存文件。----
      if (_ref.read(isOfflineProvider)) {
        final cache = _ref.read(offlineCacheManagerProvider);
        await _ref.read(offlineCacheReadyProvider.future);
        final file = cache.songFile(song.id);
        if (file != null && file.existsSync()) {
          _seekDbg(
            'offline fallback play cached file song=${song.id} '
            'path=${file.path}',
          );
          try {
            final sourceReady = await _replaceLoadedSource(
              songId: song.id,
              label: 'offline_file',
              ownsSource: () => _isPlaybackContextCurrent(
                session: debugSession,
                songId: song.id,
              ),
              setSource: (player) async {
                await player.setUrl(file.uri.toString());
              },
            );
            if (!sourceReady) return;
            await _syncPlaybackAfterSourceReady(autoPlay: autoPlay);
            if (!isCurrentSession()) return;
            await _applyPendingSeekIfNeeded();
            if (!isCurrentSession()) return;
            state = state.copyWith(
              playbackSource: PlaybackSource.stream,
              currentBitRateKbps: _resolveCurrentBitRateKbps(
                song: song,
                quality: _ref.read(effectiveQualityProvider),
                source: PlaybackSource.stream,
              ),
            );
            if (!isCurrentSession()) return;
            _clearCurrentPlaybackRetry(reason: 'playback_ready_offline');
            if (autoPlay) {
              await _scrobble(song.id, submission: false);
              if (!isCurrentSession()) return;
            }
            _seekDbg(
              'offline fallback ready song=${song.id} '
              'playerPos=${_audioPlayer?.position} duration=${state.duration}',
            );
            return;
          } catch (e) {
            Logger.warn('Offline cache playback failed: ${song.title}', e);
            // 缓存文件损坏 → 按「不可播」跳过，走下一首（计入离线连跳，D-058）。
            _handleOfflinePlaybackError(song);
            return;
          }
        }
        // [D-058 已修复] 原缺陷：离线 + 队列内歌曲全部无离线缓存 + 默认 all 模式时，
        // 逐首 _handlePlaybackError → next() 绕回队首再次命中本分支，形成无节流的
        // 紧凑无限重试（连跳节流闸在离线分支之前 return，根本走不到）。现在离线
        // 分支内的跳过经 _handleOfflinePlaybackError 单独计数，连续 ≥2 次即停止
        // 自动跳、落暂停态，不再让无缓存曲库整队列空转；成功播出后计数清零。
        // 未缓存：提示离线，沿用现有「跳过不可播」找下一首。
        Logger.info('No offline cache for: ${song.title}');
        _handleOfflinePlaybackError(song);
        return;
      }

      // 获取当前音质设置
      final effectiveQuality = _ref.read(effectiveQualityProvider);

      // [next-prefetch 消费] 在线也优先用后台预取的整轨缓存本地起播。
      // 守护进程在上一首播放期间就把本曲下完；只有「音质签名一致」才命中，
      // 旧缓存/中途改过音质都不会被误用 → 未命中照常走流。
      final prefetchFileUri = await _prefetchedFileUri(song, effectiveQuality);
      if (prefetchFileUri != null) {
        _playDbg('sid=$debugSession source=prefetch_file uri=$prefetchFileUri');
        try {
          final sourceReady = await _replaceLoadedSource(
            songId: song.id,
            label: 'prefetch_file',
            ownsSource: () => _isPlaybackContextCurrent(
              session: debugSession,
              songId: song.id,
            ),
            setSource: (player) async {
              await player.setUrl(prefetchFileUri);
            },
          );
          if (!sourceReady) return;
          // 本地文件不走服务端管道：清掉流 URL，seek 走播放器本地 seek。
          _currentStreamUrl = null;
          await _syncPlaybackAfterSourceReady(autoPlay: autoPlay);
          if (!isCurrentSession()) return;
          await _applyPendingSeekIfNeeded();
          if (!isCurrentSession()) return;
          state = state.copyWith(
            playbackSource: PlaybackSource.stream,
            currentBitRateKbps: _resolveCurrentBitRateKbps(
              song: song,
              quality: effectiveQuality,
              source: PlaybackSource.stream,
            ),
          );
          if (!isCurrentSession()) return;
          _clearCurrentPlaybackRetry(reason: 'playback_ready_prefetch_file');
          if (autoPlay) {
            await _scrobble(song.id, submission: false);
            if (!isCurrentSession()) return;
          }
          _seekDbg(
            'prefetch file ready song=${song.id} '
            'pos=${_audioPlayer?.position} duration=${state.duration}',
          );
          return;
        } catch (e) {
          // 缓存文件被淘汰/损坏：不跳歌，继续走在线流。
          Logger.warn('Prefetch file playback failed: ${song.title}', e);
          _currentStreamUrl = null;
        }
      }

      // [next-prefetch] 离线缓存关闭时的内存预取：切歌直接用内存字节喂播放器，
      // 不再等首包 + 整轨下载。未命中/音质不符 → 照常走下面的在线流。
      final memQuality = _streamQualityFor(song, effectiveQuality);
      final memBytes = _nextTrackMemoryPrefetch.take(
        song.id,
        OfflineCacheManager.qualityKey(
          format: memQuality.format,
          maxBitRate: memQuality.maxBitRate,
        ),
      );
      if (memBytes != null) {
        _playDbg(
          'sid=$debugSession source=memory_prefetch bytes=${memBytes.length}',
        );
        try {
          final sourceReady = await _replaceLoadedSource(
            songId: song.id,
            label: 'memory_prefetch',
            ownsSource: () => _isPlaybackContextCurrent(
              session: debugSession,
              songId: song.id,
            ),
            setSource: (player) async {
              await player.setAudioSource(
                MemoryAudioSource.of(
                  memBytes,
                  transcodeFormat: memQuality.format,
                  suffix: song.suffix,
                ),
              );
            },
          );
          if (!sourceReady) return;
          // 内存源不走服务端管道：seek 由播放器本地处理（MemoryAudioSource 支持 Range）。
          _currentStreamUrl = null;
          await _syncPlaybackAfterSourceReady(autoPlay: autoPlay);
          if (!isCurrentSession()) return;
          await _applyPendingSeekIfNeeded();
          if (!isCurrentSession()) return;
          state = state.copyWith(
            playbackSource: PlaybackSource.stream,
            currentBitRateKbps: _resolveCurrentBitRateKbps(
              song: song,
              quality: effectiveQuality,
              source: PlaybackSource.stream,
            ),
          );
          if (!isCurrentSession()) return;
          _clearCurrentPlaybackRetry(reason: 'playback_ready_memory_prefetch');
          if (autoPlay) {
            await _scrobble(song.id, submission: false);
            if (!isCurrentSession()) return;
          }
          return;
        } catch (e) {
          Logger.warn('Memory prefetch playback failed: ${song.title}', e);
          _currentStreamUrl = null;
        }
      }

      // 2. 流式播放
      final String? transcodeFormat = _needsTranscoding(song.suffix);
      final int? maxBitRate;
      if (transcodeFormat != null) {
        // 需要转码时：原始音质不限制码率，其它音质使用对应 maxBitRate。
        maxBitRate = effectiveQuality == AudioQualityLevel.original
            ? null
            : (effectiveQuality.maxBitRate ?? 320);
      } else if (effectiveQuality == AudioQualityLevel.original) {
        // 原始无损 — 不传 maxBitRate
        maxBitRate = null;
      } else {
        maxBitRate = effectiveQuality.maxBitRate;
      }
      final useServerTimeOffsetSeek = shouldUseServerTimeOffsetSeek(
        requestedFormat: transcodeFormat,
        requestedMaxBitRate: maxBitRate,
        sourceFormat: song.suffix,
        sourceBitRate: song.bitRate,
        // P2-3:新服务端全管道化 → 无条件 timeOffset seek(字节 Range 已死)。
        serverPipelinedHttp: _serverPipelinedHttp(),
      );

      final activeAddress = await _ensureActiveAddressForPlayback(
        session: debugSession,
        reason: 'stream_playback',
      );
      if (_playDebugSession != debugSession) {
        _playDbg(
          'sid=$debugSession abandoned while waiting for active address '
          '(current=$_playDebugSession)',
        );
        return;
      }
      if (activeAddress == null) {
        _scheduleCurrentPlaybackRetry(
          song: song,
          isPreview: false,
          autoPlay: autoPlay,
        );
        NetworkErrorNotifier.show(l10nNowCurrent().provider_network_error_no_route);
        return;
      }

      // [D-063] 续播/流转落位前移：initialPosition 非空时首载流直接带
      // timeOffset（整秒），不再先按 timeOffset=0 整曲缓冲起播、音源就绪后
      // 再整条重拉的双载 churn —— 56MB WebDAV 大文件上表现为同一首 45s 内
      // 整曲缓冲 3 次（240 日志实证），用户感知为进度条在跑却没声音。
      final resumeOffset = initialPosition ?? Duration.zero;
      final resumeOffsetSec = resumeOffset.inSeconds;
      // [D-063 补遗] 偏移首载落位宽限：与 _reloadStreamForSeek 对称，给带
      // timeOffset 的首载流同样的落位宽限，避免 Windows(media_kit) 慢起播期间
      // source 位置恒在 0 被 0 秒卡死看门狗误判为卡死 → 无谓 reload（重载又会
      // 落回从头，是「接收端总是从头播」的另一条路径）。仅在有偏移时设，
      // 普通起播语义不变。
      if (resumeOffset > Duration.zero) {
        _seekSettleUntil = DateTime.now().add(_kSeekSettleWindow);
      }
      final streamUrl = _buildStreamUrlOrThrow(
        song.id,
        session: debugSession,
        source: 'primary_stream',
        format: transcodeFormat,
        maxBitRate: maxBitRate,
        timeOffset: resumeOffsetSec > 0 ? resumeOffsetSec : null,
      );
      final isAppleHttpStream =
          _isApplePlatform && streamUrl.startsWith('http://');
      _playDbg(
        'sid=$debugSession stream_resolved '
        'quality=${effectiveQuality.name} transcode=${transcodeFormat ?? 'none'} '
        'maxBitRate=${maxBitRate ?? 'none'} appleHttp=$isAppleHttpStream '
        'timeOffsetSeek=$useServerTimeOffsetSeek '
        'url=${_summarizeStreamUrl(streamUrl)}',
      );

      if (transcodeFormat != null) {
        Logger.info(
          'Transcoding ${song.suffix} to $transcodeFormat for: ${song.title}',
        );
      } else if (maxBitRate != null) {
        Logger.info(
          'Playing bitrate-limited stream (${song.suffix}) '
          'maxBitRate=$maxBitRate: ${song.title}',
        );
      } else {
        Logger.info(
          'Playing original format (${song.suffix}): ${song.title} '
          '[quality=${effectiveQuality.name}]',
        );
      }

      // 直接流式播放（已移除边播边缓存）
      try {
        _playDbg(
          'sid=$debugSession source=direct_stream setUrl='
          '${_summarizeStreamUrl(streamUrl)}',
        );
        final sourceReady = await _replaceLoadedSource(
          songId: song.id,
          label: 'direct_stream',
          ownsSource: () => _isPlaybackContextCurrent(
            session: debugSession,
            songId: song.id,
          ),
          setSource: (player) async {
            // [D-063] 与 URL timeOffset（整秒）配对：余数（<1s）直接交给播放器
            // 起播落位（与 _reloadStreamForSeek 同一模式），音源就绪后无需
            // 再走一次 seek/重拉。
            await player.setUrl(
              streamUrl,
              initialPosition: resumeOffsetSec > 0
                  ? resumeOffset - Duration(seconds: resumeOffsetSec)
                  : null,
            );
          },
        );
        if (!sourceReady) return;
        _currentStreamUrl = streamUrl;
        _setStreamContext(
          songId: song.id,
          format: transcodeFormat,
          maxBitRate: maxBitRate,
          seekByReloadStream: useServerTimeOffsetSeek,
          // [D-063] 首载即带偏移：位置换算/通知栏/看门狗从起播第一帧起
          // 就按恢复进度走，不再有 UI 已恢复、音频还在从头的窗口。
          sourcePositionOffset: resumeOffset,
        );
        await _syncPlaybackAfterSourceReady(autoPlay: autoPlay);
        if (!isCurrentSession()) return;
        _seekDbg(
          'source=direct_stream quality=${effectiveQuality.name} '
          'format=${transcodeFormat ?? song.suffix}',
        );
      } catch (e) {
        Logger.warn('Direct stream failed: ${song.title}', e);
        rethrow;
      }

      await _applyPendingSeekIfNeeded();
      if (!isCurrentSession()) return;
      state = state.copyWith(
        currentQuality: effectiveQuality,
        playbackSource: PlaybackSource.stream,
        currentBitRateKbps: _resolveCurrentBitRateKbps(
          song: song,
          quality: effectiveQuality,
          source: PlaybackSource.stream,
          maxBitRate: maxBitRate,
        ),
      );

      if (!isCurrentSession()) return;
      _clearCurrentPlaybackRetry(reason: 'playback_ready_stream');

      // 上报"正在播放"
      if (autoPlay) {
        await _scrobble(song.id, submission: false);
        if (!isCurrentSession()) return;
      }

      Logger.info('Playing: ${song.title}');

      // 触发背景缓存：当前曲 + 实际即将播放的下一首（随机模式按随机语义取样）+ 当前曲封面。
      // [next-prefetch] 下一首只解析一次：离线缓存守护与内存预取共用同一结果
      //（随机模式会预计算并消费索引，重复调用会各算各的）。
      final upcomingForPrefetch = _resolveUpcomingSongForCache();
      if (!_ref.read(offlineCacheSettingsProvider).enabled) {
        // 离线缓存关闭 → 用内存预取补位：在线播放也不等下一首整轨下载。
        unawaited(_prefetchUpcomingInMemory(upcomingForPrefetch, effectiveQuality));
      }
      unawaited(
        _ref
            .read(offlineCacheDaemonProvider)
            .onSongStartedOnline(
              song: song,
              queue: playQueue,
              index: playIndex,
              upcomingSong: upcomingForPrefetch,
            ),
      );

      _seekDbg(
        'playSong ready song=${song.id} currentPos=${_audioPlayer?.position} '
        'duration=${state.duration}',
      );
      _playDbg(
        'sid=$debugSession playSong ready '
        'playerPos=${_audioPlayer?.position} '
        'buffered=${_audioPlayer?.bufferedPosition} '
        'duration=${_audioPlayer?.duration} '
        'stream=${_summarizeStreamUrl(_currentStreamUrl)}',
      );

      // 预探测接下来可能播放的歌曲是否可用（与主项目前端 probeUpcoming 一致）
      if (autoPlay) {
        unawaited(_probeUpcoming());
      }
    } catch (e) {
      Logger.error('Failed to play song', e);
      _seekDbg('playSong failed song=${song.id} err=$e');

      // 如果在重试前用户已切歌（新的 playSong 被调用），放弃本次重试
      if (_playDebugSession != debugSession) {
        _playDbg(
          'sid=$debugSession abandoned (current=$_playDebugSession), '
          'skip transcoding retry',
        );
        return;
      }

      final hasAvailableRoute = await _refreshRoutesAndCheckAvailability();
      if (!hasAvailableRoute) {
        _scheduleCurrentPlaybackRetry(
          song: song,
          isPreview: false,
          autoPlay: autoPlay,
        );
        NetworkErrorNotifier.show(l10nNowCurrent().provider_network_error_no_route);
        return;
      }

      // 路由刷新后再次检查会话
      if (_playDebugSession != debugSession) {
        _playDbg(
          'sid=$debugSession abandoned after route refresh '
          '(current=$_playDebugSession)',
        );
        return;
      }

      // 如果播放失败且没有转码过，尝试转码播放
      if (_needsTranscoding(song.suffix) == null) {
        Logger.info('Original format failed, retrying with MP3 transcoding');
        await _playWithTranscoding(
          song,
          queue: queue,
          index: index,
          debugSession: debugSession,
          autoPlay: autoPlay,
        );
        // 转码路径内部自行处理成功/失败（失败会走 _handlePlaybackError 跳下一首）。
        return;
      }

      // 已尝试转码仍失败（或音源加载阶段就失败、本就不走转码）：
      // 自动跳到下一首，避免"播放失败后卡在第一首"（对齐主项目前端
      // localHandlePlaybackError；无停播阈值，坏歌无限跳）。
      _handlePlaybackError(song.id);
    }
  }

  /// 使用转码方式播放（降级方案）
  Future<void> _playWithTranscoding(
    Song song, {
    List<Song>? queue,
    int? index,
    int? debugSession,
    bool autoPlay = true,
  }) async {
    // 会话已被更新的 playSong 取代，放弃本次转码重试
    final sid = debugSession ?? _playDebugSession;
    bool isCurrentSession() =>
        _isPlaybackContextCurrent(session: sid, songId: song.id);
    // [D-062] 已按用户决策删除（2026-10-07）：原入口/setUrl/post-setup 三处
    // `debugSession != null && _playDebugSession != debugSession` 守卫为防御性
    // 死代码 —— 调用点（playSong 失败回退）进方法前已做两次会话检查且其间
    // 无 await，入口条件恒 false；方法内后两道守卫与紧邻的 isCurrentSession()
    // 之间同样无 await（batch39 坐实）。真正可达的会话检查（catch 内路由刷新
    // 之后的守卫与各 isCurrentSession()）全部保留。

    try {
      final streamUrl = _buildStreamUrlOrThrow(
        song.id,
        session: sid,
        source: 'transcoding_retry',
        format: 'mp3', // 转码为 MP3
        maxBitRate: 320,
      );
      final useServerTimeOffsetSeek = shouldUseServerTimeOffsetSeek(
        requestedFormat: 'mp3',
        requestedMaxBitRate: 320,
        sourceFormat: song.suffix,
        sourceBitRate: song.bitRate,
        // P2-3:同上,转码重试路径同样受服务端管道化影响。
        serverPipelinedHttp: _serverPipelinedHttp(),
      );
      final isAppleHttpStream =
          _isApplePlatform && streamUrl.startsWith('http://');

      Logger.info('Retrying with MP3 transcoding: ${song.title}');
      _playDbg(
        'sid=${debugSession ?? _playDebugSession} transcoding retry '
        'song=${song.id} appleHttp=$isAppleHttpStream '
        'url=${_summarizeStreamUrl(streamUrl)}',
      );

      try {
        _playDbg(
          'sid=${debugSession ?? _playDebugSession} '
          'source=direct_stream_transcoding setUrl='
          '${_summarizeStreamUrl(streamUrl)}',
        );
        final sourceReady = await _replaceLoadedSource(
          songId: song.id,
          label: 'direct_stream_transcoding',
          ownsSource: () =>
              _isPlaybackContextCurrent(session: sid, songId: song.id),
          setSource: (player) async {
            await player.setUrl(streamUrl);
          },
        );
        if (!sourceReady) return;
        _currentStreamUrl = streamUrl;
        _setStreamContext(
          songId: song.id,
          format: 'mp3',
          maxBitRate: 320,
          seekByReloadStream: useServerTimeOffsetSeek,
        );
        await _syncPlaybackAfterSourceReady(autoPlay: autoPlay);
        if (!isCurrentSession()) return;
        _seekDbg('source=direct_stream_transcoding mp3 song=${song.id}');
      } catch (e) {
        _playDbg(
          'sid=${debugSession ?? _playDebugSession} '
          'source=direct_stream_transcoding setUrl failed err=$e',
        );
        rethrow;
      }

      await _applyPendingSeekIfNeeded();
      if (!isCurrentSession()) return;
      final effectiveQuality = _ref.read(effectiveQualityProvider);
      state = state.copyWith(
        currentQuality: effectiveQuality,
        playbackSource: PlaybackSource.stream,
        currentBitRateKbps: _resolveCurrentBitRateKbps(
          song: song,
          quality: effectiveQuality,
          source: PlaybackSource.stream,
          maxBitRate: 320,
        ),
      );
      _clearCurrentPlaybackRetry(reason: 'playback_ready_transcoding');

      // 上报"正在播放"
      if (autoPlay) {
        await _scrobble(song.id, submission: false);
        if (!isCurrentSession()) return;
      }
    } catch (e) {
      Logger.error('Failed to play song even with transcoding', e);
      final hasAvailableRoute = await _refreshRoutesAndCheckAvailability();
      if (debugSession != null && _playDebugSession != debugSession) {
        _playDbg(
          'sid=$sid transcoding retry abandoned after route refresh '
          '(current=$_playDebugSession)',
        );
        return;
      }
      if (!hasAvailableRoute) {
        _scheduleCurrentPlaybackRetry(
          song: song,
          isPreview: false,
          autoPlay: autoPlay,
        );
        NetworkErrorNotifier.show(l10nNowCurrent().provider_network_error_no_route);
        return;
      }
      // 有可用线路但转码仍失败 → 自动跳到下一首，避免"卡在第一首"。
      // （对齐主项目前端 localHandlePlaybackError；连续失败会继续向前跳过，
      //  仅整队不可播时才停止并提示。）
      _handlePlaybackError(song.id);
    }
  }


  /// 更新系统媒体信息（Android 通知栏 / Windows SMTC 音量浮层）
  void _updateMediaItem(Song song) {
    final previewCover = song.previewCoverUrl?.trim();
    final coverArtUrl =
        song.isPreview && previewCover != null && previewCover.isNotEmpty
        ? previewCover
        : (song.coverArt != null
              ? _apiClient.getCoverArtUrl(song.coverArt!, size: 300)
              : null);
    final safeCoverArtUrl = coverArtUrl?.trim();

    final mediaItem = MediaItem(
      id: song.id,
      title: song.title,
      artist: song.artist ?? 'Unknown Artist',
      album: song.album ?? 'Unknown Album',
      duration: song.duration != null
          ? Duration(seconds: song.duration!)
          : null,
      artUri: safeCoverArtUrl != null && safeCoverArtUrl.isNotEmpty
          ? Uri.parse(safeCoverArtUrl)
          : null,
      // 通知栏心形的初值：handler 不持有 Songs 模型，只能靠 extras 带过去
      // （Bundle 只安全承载基础类型，用 '1'/'0' 而不是 bool）。
      extras: {'starred': song.starred ? '1' : '0'},
    );

    _audioHandler?.updateMediaItem(mediaItem);

    // Windows SMTC：推送歌名/歌手/专辑/封面，并把时间轴重置到新歌起点。
    _smtc?.updateMetadata(
      title: song.title,
      artist: song.artist ?? 'Unknown Artist',
      album: song.album ?? 'Unknown Album',
      thumbnail: safeCoverArtUrl,
    );
    _syncSmtc();
  }

  /// 把当前播放状态同步到 Windows SMTC（音量浮层媒体卡片）。
  /// SMTC 由系统按播放状态自行推进显示位置，只在关键节点推送即可：
  /// 切歌（重置时间轴）、播放/暂停切换、seek 完成、投屏进度 tick。
  void _syncSmtc() {
    final smtc = _smtc;
    if (smtc == null) return;
    smtc.updateStatus(
      playing: state.isPlaying,
      position: state.position,
      duration: state.duration,
    );
  }

  /// 投屏/直投期间，用投屏进度驱动系统播控中心（通知/锁屏进度条）。
  /// 本机此时已暂停、位置不再自增，若不喂给播控中心其进度会定住在投屏那一刻。
  void updateNotificationCastProgress({
    required bool active,
    required bool playing,
    required Duration position,
  }) {
    _audioHandler?.setCastProgress(
      active: active,
      playing: playing,
      position: position,
    );
    // Windows SMTC 同样由投屏进度驱动（本机暂停时进度会定住）。
    _smtc?.updateStatus(
      playing: playing,
      position: position,
      duration: state.duration,
    );
  }

  // ==================== 通知栏的远端控制路由 ====================
  //
  // 通知栏和首页是同一套语义，也是**同一份实现**：命令直接转调
  // effective_playback_provider 里的入口（首页按钮调的是同一批函数），
  // 链路优先级、失败回退、日志全部只有一处定义，不会各改一处而漂移。
  //
  // 判据复用首页那套「选择」：链路 B 直投选中优先于链路 A 投屏选中，
  // 而不是「谁正在出声」—— 后者会随设备缓冲/暂停/离线抖动，
  // 导致同一次点击在不同时刻打到不同设备上。

  /// 通知栏当前控制目标是不是远端设备。
  ///
  /// 桌面/web 没有 audio_service 通知，恒 false，保持既有行为。
  bool _isRemoteControlTarget() {
    if (kIsWeb || _isDesktopPlatform) return false;
    try {
      if (ref.read(dlnaCastProvider.select((s) => s.isCasting))) return true;
      return ref.read(castPeerControllerProvider).activePeer != null;
    } catch (_) {
      // 拆卸中 / provider 未就绪：按本机处理，绝不把命令丢给不存在的远端。
      return false;
    }
  }

  /// 通知栏播放键：确保「当前选中的设备」在播（不是 toggle）。
  Future<void> _remoteResume() {
    // 恢复期系统/通知栏的 play 也不能下发远端：控制目标可能刚被自动选中，
    // 一条 play/pause 就会改变别人的播放状态。
    if (sessionPersister.isRestoringPlaybackSession ||
        _restoreSuppressRemotePause) {
      Logger.debugWithTag(
        _playerLogTag,
        'remote resume suppressed during playback session restore',
      );
      return Future<void>.value();
    }
    return resumeEffectivePlaybackWith(ref.read);
  }

  /// 通知栏暂停键：两条链路都幂等。
  Future<void> _remotePause() {
    // 启动恢复用 playSong(autoPlay:false) 会走 audioHandler.pause() →
    // onRemotePause；若此时已自动选中远端(M6)，会把「本机恢复暂停」误下发成
    // 远端暂停（关着「打开时自动播放」冷启动必现）。恢复租约内只暂停本机，
    // 绝不下发远端；本地 _audioPlayer 已由 playSong 暂停。
    if (sessionPersister.isRestoringPlaybackSession ||
        _restoreSuppressRemotePause) {
      Logger.debugWithTag(
        _playerLogTag,
        'remote pause suppressed during playback session restore',
      );
      return Future<void>.value();
    }
    return pauseEffectivePlaybackWith(ref.read);
  }

  /// 通知栏下一首：命令当前选中的设备换歌（绝不在本机开播）。
  Future<void> _remoteNext() async {
    await nextEffectivePlaybackWith(ref.read);
  }

  /// 通知栏上一首。
  Future<void> _remotePrevious() async {
    await previousEffectivePlaybackWith(ref.read);
  }

  /// 通知栏进度跳转：设备进度条上的 seek 必须下发给设备本身。
  Future<void> _remoteSeek(Duration position) =>
      seekEffectivePlaybackWith(ref.read, position);


  /// 启动播放但不阻塞当前流程。
  /// just_audio 的 play() Future 会在暂停/结束时才完成，不能在切歌流程里 await。
  void _startPlayback({bool fadeIn = true}) {
    final player = _audioPlayer;
    if (player == null) return;
    final songId = state.currentSong?.id;
    unawaited(
      player.play().catchError((error) {
        Logger.warn('Failed to start playback', error);
        _handlePlaybackError(songId);
      }),
    );
    if (fadeIn) {
      _fadeIn();
    }
  }

  /// 播放失败自动跳过：无停播阈值，无限跳（用户拍板，2026-09-09）。
  /// 不记死歌 —— 坏歌每次都真试，服务端换源治愈（probe/拉流写回新链）后
  /// 自动复活；顺序模式到队尾自然结束，循环模式由用户手动停。
  ///
  /// 节流历史（2026-09-16 → 2026-09-17 修正）：最初为防坏源成片全速连发
  /// 拉流/探测灌爆反代，改成用 `Future.delayed` 冻结 `next()`。这会让播放器
  /// 停在失败态（isPlaying=false、currentSong 不推进），本机实时状态上报
  /// 变成「无在播歌」→ 流转播放页对端读不到歌曲/封面（v5.0.9 回归）。现改为：
  /// **永远同步推进 `next()`**，保证 state/currentIndex 连贯、上报链路不受影
  /// 响（不阻塞状态推进）。每首歌仍会被真试那一遍。
  void _handlePlaybackError(String? songId) {
    if (!mounted) return;
    _consecutiveFailSkips += 1;
    Logger.warnWithTag(
      _playerLogTag,
      'play fail songId=$songId, auto-skip '
      'consecutive=$_consecutiveFailSkips',
    );
    // 合并提示（仅一次/失败串）：连续自动跳过达到阈值时告诉用户「不是你点错了」。
    // 注意：**只提示、不停止**——不停播/不落暂停态，跳过语义与本契约均不变。
    if (shouldNotifyFailSkipStreak(consecutiveFailSkips: _consecutiveFailSkips)) {
      ToastNotifier.show(
        l10nNowCurrent().provider_playback_skipped_many(_consecutiveFailSkips),
        kind: MusicFlowMessageKind.warning,
      );
    }
    // 同步推进下一首（不延迟）：状态连贯,流转播放/实时上报/远端镜像读到的
    // currentSong 始终是「正在/即将演唱」的下一首,不会因停留失败态而缺歌。
    // [D-031 已修复] 跳链是 fire-and-forget：next() 内部若再抛（如下一首的
    // 解析/加载路径异常），异常不得作为未捕获的 Future 错误冒出本方法 ——
    // 捕获后记日志即可，失败详情可在诊断日志里定位。
    unawaited(
      next().catchError((Object e, StackTrace st) {
        Logger.errorWithTag(_playerLogTag, 'auto-skip next() failed', e);
      }),
    );
  }

  /// 离线分支的连续失败跳过计数（D-058）：离线时连跳节流闸（_replaceLoadedSource）
  /// 不可达，这里单独计数；连续 ≥2 首不可播即停止自动跳并落暂停态，
  /// 避免全无缓存的队列被紧凑无限重试打满播放线程。成功播出后清零。
  int _offlineFailSkips = 0;

  /// 离线分支专用失败跳过（D-058）：前 1 次仍照常跳下一首（本地曲可能只是
  /// 误判无缓存），连续第 2 次起停止自动跳、落暂停态。
  void _handleOfflinePlaybackError(Song song) {
    _offlineFailSkips += 1;
    if (_offlineFailSkips >= 2) {
      _offlineFailSkips = 0;
      Logger.warnWithTag(
        _playerLogTag,
        'offline: consecutive unplayable skips hit threshold, stop auto-skip '
        '(song=${song.id}), falling back to paused state',
      );
      unawaited(pause());
      return;
    }
    _handlePlaybackError(song.id);
  }


  Future<void> _syncPlaybackAfterSourceReady({required bool autoPlay}) async {
    // 真正播出一首后清零失败连跳计数,供日志反映当前失败段的长短。
    _consecutiveFailSkips = 0;
    _offlineFailSkips = 0; // 有歌真正播出来 → 离线连跳保护复位（D-058）
    _nativePlayerRebuiltForStuck = false; // 引擎已确认恢复健康，允许下次再兜底
    // 学习音频倍速：新音源就绪后重放一次。just_audio 换源后速度可能回到 1.0,
    // 不重放会表现为「开了倍速后下一首按原速/异常停住」。
    await _applyEffectivePlaybackSpeed();
    if (autoPlay) {
      _startPlayback();
      return;
    }

    _cancelFade();
    await _audioPlayer?.pause();
    // 恢复期（含恢复 fire-and-forget 之后的源就绪回调）只暂停本机；
    // audioHandler.pause 会经 onRemotePause 打到已选中的远端/群组。
    if (!_restoreSuppressRemotePause) await _audioHandler?.pause();
    if (mounted && state.isPlaying) {
      state = state.copyWith(isPlaying: false);
    }
    _restoreSuppressRemotePause = false;
  }

  // ---------------------------------------------------------------------------
  // 淡入淡出
  // ---------------------------------------------------------------------------


  /// 播放队列
  ///
  /// [shuffleRandomStart] 为 true 且当前处于随机模式时，随机挑选一首作为
  /// 「洗牌后的列表」第一首，而不是固定从队列原顺序第 0 首开始。仅用于
  /// 「播放整个歌单/列表」的从头播放语义；显式点了某首（调用方传入具体
  /// index 而非该标记）则保持「点哪首播哪首」。
  Future<void> playQueue(
    List<Song> songs, {
    int startIndex = 0,
    bool shuffleRandomStart = false,
    /// 流转/恢复场景:起播后应落到的进度。经 playSong 的 pendingSeek 管线在
    /// 音源就绪后自动 seek 到位(见 playSong.initialPosition 注释)。
    Duration? initialPosition,
  }) async {
    if (songs.isEmpty) return;
    var effectiveIndex = startIndex;
    if (shuffleRandomStart && state.shuffleEnabled && songs.length > 1) {
      // 打乱后的列表第一首 = 从全部曲目中随机挑一个索引，语义与主项目
      // shuffle 模式的随机起点一致；同曲不因随机起点而跳过。
      effectiveIndex = _random.nextInt(songs.length);
    }
    effectiveIndex = effectiveIndex.clamp(0, songs.length - 1);
    await playSong(
      songs[effectiveIndex],
      queue: songs,
      index: effectiveIndex,
      initialPosition: initialPosition,
    );
  }
  /// 把歌曲追加到当前播放队列**尾部**,不打断正在播放的那一首。
  ///
  /// 用于「歌单自动补齐」:起播时库里还匹配不上的条目,服务端在后台重新搜到并
  /// 入库之后,再把它们接在当前队列尾,接上就能按现有播放模式继续往下听。
  /// 只增长队尾、不动 [PlayerState.currentIndex],当前这一首以及它之前的顺序
  /// 完全不受影响 —— 已经听到的部分不会因为补齐而错位。
  Future<void> appendToQueue(List<Song> songs) async {
    if (songs.isEmpty) return;
    state = state.copyWith(queue: <Song>[...state.queue, ...songs]);
  }

  /// 播放试听歌曲。
  Future<void> playPreviewSong(Song song) async {
    await playSong(song);
  }

  Future<void> _playPreviewSongInternal(
    Song song, {
    required List<Song> queue,
    required int index,
    bool autoPlay = true,
  }) async {
    final debugSession = ++_playDebugSession;
    _transportRequestGeneration += 1;
    bool isCurrentSession() =>
        _isPlaybackContextCurrent(session: debugSession, songId: song.id);
    _clearCurrentPlaybackRetry(
      reason: 'play_preview_started',
      preserveRetrying: _retryingCurrentPlayback,
    );

    late final Song resolvedSong;
    try {
      resolvedSong = await _resolvePreviewSongForPlayback(song);
    } catch (e) {
      Logger.error('Failed to resolve preview song', e);
      if (_playDebugSession == debugSession) {
        // 试听链接解析失败 → 在当前试听队列内自动跳下一首（不记死歌）。
        // 注意:此处 state 尚未切换到本试听队列,不能走 _handlePlaybackError
        // (它的 next() 会推进旧队列),只能在本队列内就地跳转。
        final nextIdx = index + 1;
        if (nextIdx < queue.length) {
          await playSong(
            queue[nextIdx],
            queue: queue,
            index: nextIdx,
            autoPlay: autoPlay,
          );
        } else {
          NetworkErrorNotifier.show(l10nNowCurrent().provider_preview_link_parse_failed);
        }
      }
      return;
    }
    if (_playDebugSession != debugSession) return;

    final streamUrl = resolvedSong.previewStreamUrl?.trim() ?? '';
    final previewHeaders = resolvedSong.previewRequestHeaders;
    final previewQueue = resolvePreviewPlaybackQueue(
      queue: queue,
      preferredIndex: index,
      unresolvedSong: song,
      resolvedSong: resolvedSong,
    );
    final playQueue = previewQueue.queue;
    final playIndex = previewQueue.index;

    if (!autoPlay) {
      _cancelFade();
      await _audioPlayer?.pause();
      await _audioHandler?.pause();
      if (_playDebugSession != debugSession) return;
    }

    _clearPendingSeek();
    _currentStreamUrl = null;
    _invalidateLoadedSource(reason: 'play_preview_started');
    _invalidateSeekRequests();
    _clearStreamContext();
    _clearForcedNext();
    _isHandlingCompletion = false;
    _completionHandlingSongId = null;
    resetPositionTracking(Duration.zero);
    _loggedDurationUnavailableForSong = false;
    _loggedDurationMismatchForSong = false;

    final initialDuration = resolvedSong.duration != null
        ? Duration(seconds: resolvedSong.duration!)
        : Duration.zero;

    state = state.copyWith(
      currentSong: resolvedSong,
      queue: playQueue,
      currentIndex: playIndex,
      position: Duration.zero,
      duration: initialDuration,
      currentBitRateKbps: 0,
    );

    _updateMediaItem(resolvedSong);

    try {
      _playDbg(
        'sid=$debugSession preview setUrl song=${resolvedSong.id} '
        'queue=${playQueue.length} index=$playIndex '
        'url=${_summarizeStreamUrl(streamUrl)} '
        'headers=${previewHeaders.keys.join(",")}',
      );
      final sourceReady = await _replaceLoadedSource(
        songId: resolvedSong.id,
        label: 'preview',
        ownsSource: () => _isPlaybackContextCurrent(
          session: debugSession,
          songId: resolvedSong.id,
        ),
        setSource: (player) async {
          await player.setUrl(streamUrl, headers: previewHeaders);
        },
      );
      if (!sourceReady) return;
      _currentStreamUrl = streamUrl;
      _setStreamContext(
        songId: resolvedSong.id,
        format: null,
        maxBitRate: null,
        // 试听流同样是**本服务端**的实时管道流(`/rest/stream-remote`,后端与
        // `/rest/stream` 一样吃 timeOffset):原先这里硬编码 false,等于宣告
        // 「这条流只能靠源内 seek」—— 而实时管道流根本不可字节 seek,于是拖
        // 进度条必然从头播。按地址事实判定,而不是写死。
        seekByReloadStream: isServerStreamUrl(streamUrl),
      );
      await _syncPlaybackAfterSourceReady(autoPlay: autoPlay);
      if (!isCurrentSession()) return;
      await _applyPendingSeekIfNeeded();
      if (!isCurrentSession()) return;
      state = state.copyWith(
        currentQuality: AudioQualityLevel.original,
        playbackSource: PlaybackSource.stream,
        currentBitRateKbps: _resolveCurrentBitRateKbps(
          song: resolvedSong,
          quality: AudioQualityLevel.original,
          source: PlaybackSource.stream,
          maxBitRate: _normalizeBitRateKbps(resolvedSong.bitRate),
        ),
      );
      _clearCurrentPlaybackRetry(reason: 'playback_ready_preview');
    } catch (e) {
      Logger.error('Failed to play preview song', e);
      if (_playDebugSession != debugSession) {
        _playDbg(
          'sid=$debugSession preview abandoned after failure '
          '(current=$_playDebugSession)',
        );
        return;
      }
      final hasAvailableRoute = await _refreshRoutesAndCheckAvailability();
      if (_playDebugSession != debugSession) {
        _playDbg(
          'sid=$debugSession preview abandoned after route refresh '
          '(current=$_playDebugSession)',
        );
        return;
      }
      if (!hasAvailableRoute) {
        _scheduleCurrentPlaybackRetry(
          song: resolvedSong,
          isPreview: true,
          autoPlay: autoPlay,
        );
        NetworkErrorNotifier.show(l10nNowCurrent().provider_preview_play_no_route);
        return;
      }
      // 有可用线路但试听仍失败 → 自动跳到下一首，避免"卡在试听首曲"。
      // （对齐本机链路 localHandlePlaybackError；连续失败会继续向前跳过，
      //  仅整队不可播时才停止并提示。）
      _handlePlaybackError(resolvedSong.id);
    }
  }

  /// 试听歌曲可以先作为普通队列项加入；真正轮到播放时再补齐临时 URL。
  ///
  /// 注意：临时签名 URL（网易/QQ 等）通常分钟级就过期，**不能跨进程复用**。
  /// 会话恢复（isRestoringPlaybackSession）时为上次进程内下发的 URL 早已失效，
  /// 必须强制重新解析一次；只有同进程内正在播放（未经过重启）才可复用已有 URL。
  Future<Song> _resolvePreviewSongForPlayback(Song song) async {
    final existingUrl = song.previewStreamUrl?.trim() ?? '';
    if (existingUrl.isNotEmpty &&
        !sessionPersister.isRestoringPlaybackSession) {
      return song;
    }

    final source = song.previewSource?.trim() ?? '';
    final trackId = song.previewTrackId?.trim() ?? '';
    // 恢复进程内旧临时 URL 已过期：若可重新解析则强制重解析；缺 source/trackId
    // 无法重解析时退回既有 URL（尽力而为，避免把会话恢复成死歌）。
    if (sessionPersister.isRestoringPlaybackSession &&
        source.isNotEmpty &&
        trackId.isNotEmpty) {
      // fallthrough 到下方 resolveSongUrl
    } else if (existingUrl.isNotEmpty) {
      return song;
    }
    if (source.isEmpty || trackId.isEmpty) {
      throw StateError('preview song missing source/trackId');
    }

    final client = _ref.read(gdMusicApiClientProvider);
    final resolved = await client.resolveSongUrl(
      source: source,
      trackId: trackId,
    );

    var coverUrl = song.previewCoverUrl?.trim();
    final picId = song.previewPicId?.trim() ?? '';
    if ((coverUrl == null || coverUrl.isEmpty) && picId.isNotEmpty) {
      coverUrl = await client.resolveCoverUrl(source: source, picId: picId);
    }

    return song.copyWith(
      previewStreamUrl: resolved.url,
      previewCoverUrl: coverUrl,
      previewQualityLabel: resolved.qualityLabel,
      previewRequestHeaders: resolved.requiredHeaders,
      bitRate: resolved.bitRateKbps,
      suffix: resolved.suffix ?? song.suffix,
    );
  }

  /// 播放/暂停
  Future<void> togglePlayPause() async {
    if (state.isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  /// 设置本机播放音量（0.0~1.0，对齐主项目前端 setVolume）。
  /// 立即作用于 just_audio，持久化改为**延迟批量**写入（防抖），
  /// 避免滑杆松手时同步 IO / 平台通道写入阻塞 UI（Windows 上会假死数秒）。
  /// 会话周期（persistPlaybackSession）也会顺带落盘音量，双保险兜底。
  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0).toDouble();
    if (mounted) {
      state = state.copyWith(volume: clamped);
    }
    _audioPlayer?.setVolume(clamped);
    _schedulePersistVolume();
  }

  /// 音量持久化防抖：松手后 1s 内没有新的调整才真正落盘。
  void _schedulePersistVolume() {
    _volumePersistTimer?.cancel();
    _volumePersistTimer = Timer(const Duration(seconds: 1), () async {
      _volumePersistTimer = null;
      try {
        await LocalStorage.setPlayerVolume(state.volume);
      } catch (e) {
        Logger.warnWithTag(
          _playerLogTag,
          'failed to persist player volume: ${state.volume}',
          e,
        );
      }
    });
  }

  /// 拖动音量滑块时的实时跟随：只改状态与播放器音量，**不落盘**。
  /// 避免每次 onChanged 都写 SharedPreferences 造成卡顿/窗口假死；
  /// 松手时由 [setVolume] 统一持久化。
  void setVolumeLive(double volume) {
    final clamped = volume.clamp(0.0, 1.0).toDouble();
    if (mounted) {
      state = state.copyWith(volume: clamped);
    }
    _audioPlayer?.setVolume(clamped);
  }

  /// 启动时恢复本机音量（默认 0.8）。
  Future<void> _restorePlayerVolume() async {
    try {
      final saved = await LocalStorage.getPlayerVolume();
      // 不能加 `if (!mounted) return;`：桌面端 SharedPreferences 读取极快，
      // 常在第一个 widget 订阅前就完成，此时 mounted=false 会导致音量永远
      // 停在默认 1.0（每次重开都是 100%）。同步通知基类 在无监听者时赋值
      // 同样安全，后续监听者会拿到最新 state。
      state = state.copyWith(volume: saved);
      _audioPlayer?.setVolume(saved);
      Logger.infoWithTag(
        _playerLogTag,
        'restored player volume: $saved',
      );
    } catch (e) {
      Logger.warnWithTag(_playerLogTag, 'failed to restore player volume', e);
    }
  }

  // ---------------------------------------------------------------------------
  // 播放倍速
  // ---------------------------------------------------------------------------

  /// 当前应生效的播放速度：学习音频与普通音乐共用同一档位（默认 1.0）。
  ///
  /// 实际写入播放器的时机统一收敛到 [_applyEffectivePlaybackSpeed]。
  double get effectivePlaybackSpeed => state.playbackSpeed;

  /// 设置播放倍速（0.5~2.0，持久化，切歌后保持）。
  Future<void> setPlaybackSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 2.0).toDouble();
    if (!mounted) return;
    if (state.playbackSpeed == clamped) return;
    state = state.copyWith(playbackSpeed: clamped);
    unawaited(LocalStorage.setPlaybackRate(clamped));
    await _applyEffectivePlaybackSpeed();
  }

  /// 把「当前应生效的速度」写进播放器。
  ///
  /// 每次音源就绪都要重放一次：just_audio 载入新源后速度可能回到 1.0，
  /// 不重放就会出现「开了倍速后下一首按原速播/不继续播」的问题。
  Future<void> _applyEffectivePlaybackSpeed() async {
    final player = _audioPlayer;
    if (player == null) return;
    final speed = effectivePlaybackSpeed;
    try {
      if (player.speed != speed) {
        await player.setSpeed(speed);
      }
      _playDbg('playback speed applied: $speed song=${state.currentSong?.id}');
    } catch (e) {
      Logger.warnWithTag(_playerLogTag, 'failed to apply playback speed', e);
    }
  }

  /// 启动时恢复播放倍速（默认 1.0）。
  Future<void> _restorePlaybackSpeed() async {
    try {
      final rate = await LocalStorage.getPlaybackRate();
      state = state.copyWith(playbackSpeed: rate);
      await _applyEffectivePlaybackSpeed();
      Logger.infoWithTag(_playerLogTag, 'restored playback rate: $rate');
    } catch (e) {
      Logger.warnWithTag(_playerLogTag, 'failed to restore playback rate', e);
    }
  }

  /// 暂停（带淡出）
  ///
  /// [localOnly] = true 时**只暂停本机播放器**，不把 pause 转发给
  /// audioHandler（否则会经 onRemotePause 打到当前选中的远端/群组）。
  /// 切换控制目标等本机动作必须走 localOnly。
  Future<void> pause({bool localOnly = false}) async {
    final playbackSession = _playDebugSession;
    // 入口留痕(同 play):暂停/播放互顶时先看调用序列。
    _seekDbg(
      'pause entry song=${state.currentSong?.id} '
      'playing=${_audioPlayer?.playing}',
    );
    final transportRequest = ++_transportRequestGeneration;
    final durationMs = _ref.read(crossfadeDurationMsProvider);
    if (durationMs > 0 && state.isPlaying) {
      await _fadeOutForPause();
      if (_playDebugSession != playbackSession ||
          _transportRequestGeneration != transportRequest) {
        return;
      }
    }
    // 用户主动暂停：清除「期望自动播放」意图，避免 0 秒卡死看门狗
    // 把停在起点的暂停歌曲误判为卡死而去重载/自动播放。
    _expectingAutoplay = false;
    // 用户/控制目标切换触发的暂停：恢复期的远端抑制到此为止。
    _restoreSuppressRemotePause = false;
    await _audioPlayer?.pause();
    if (_playDebugSession != playbackSession ||
        _transportRequestGeneration != transportRequest) {
      return;
    }
    if (!localOnly) await _audioHandler?.pause();
  }

  /// 播放（从暂停恢复，不使用淡入——淡入淡出仅用于切歌）
  Future<void> play() {
    // 用户主动恢复播放：恢复期的远端抑制到此为止。
    _restoreSuppressRemotePause = false;
    // 空会话守卫：没有当前曲就没有「可恢复的播放」。just_audio 的已加载源在
    // stop() 之后仍然存在，不拦的话一次 play() 就能把已清空的会话复活 ——
    // 表现为「迷你条写着未在播放，却在放刚才那首歌」。迷你条播放键常驻渲染，
    // 这个入口必须自己把关。
    if (state.currentSong == null) return Future<void>.value();
    // 入口留痕:"没点就出声"的主诉先看这里(谁调了 play)。
    _seekDbg(
      'play entry song=${state.currentSong?.id} '
      'playing=${_audioPlayer?.playing} state=${_audioPlayer?.processingState.name}',
    );
    _transportRequestGeneration += 1;
    _cancelFade(); // 取消任何进行中的淡入淡出，恢复音量到 1.0
    _startPlayback(fadeIn: false);
    return Future<void>.value();
  }

  /// 暂停前的淡出：音量降到 0 后返回，由 pause() 执行实际暂停。
  Future<void> _fadeOutForPause() async {
    _cancelFade();
    final durationMs = _ref.read(crossfadeDurationMsProvider);
    if (durationMs <= 0) return;
    final player = _audioPlayer;
    if (player == null || !player.playing) return;

    final fadeMs = durationMs ~/ 2;
    const stepMs = 20;
    final steps = (fadeMs / stepMs).ceil().clamp(1, 500);
    // 从用户设置音量淡出到 0（暂停后 play() 恢复用户音量）
    final volumeStep = state.volume / steps;
    var currentVolume = state.volume;

    final completer = Completer<void>();
    _fadeCompleter = completer;
    _fadeTimer = Timer.periodic(const Duration(milliseconds: stepMs), (timer) {
      currentVolume = (currentVolume - volumeStep).clamp(0.0, state.volume);
      player.setVolume(currentVolume);
      if (currentVolume <= 0.0) {
        timer.cancel();
        _fadeTimer = null;
        if (identical(_fadeCompleter, completer)) {
          _fadeCompleter = null;
        }
        if (!completer.isCompleted) completer.complete();
      }
    });

    return completer.future;
  }

  /// 上一首
  Future<void> previous() async {
    // 入口留痕:切歌是"进度归零/曲目乱跳"类问题的第一嫌疑,先记谁调的、
    // 从哪到哪(是否用户手势看调用栈,此处只记状态变迁)。
    _seekDbg(
      'previous entry from=${state.currentSong?.id}@${state.currentIndex} '
      'hasPrevious=${state.hasPrevious} shuffle=${state.shuffleEnabled}',
    );
    if (!state.hasPrevious) return;

    _clearForcedNext();

    if (state.shuffleEnabled) {
      final historyIndex = _takeLastValidBackHistoryIndex();
      final previousIndex = historyIndex ?? _getQueuePreviousIndex();
      if (previousIndex == null) return;

      if (historyIndex != null) {
        final currentEntry = _currentShuffleEntry(
          queue: state.queue,
          song: state.currentSong,
          index: state.currentIndex,
        );
        if (currentEntry != null) {
          _shuffleHistory.pushForward(currentEntry);
        }
      } else {
        _shuffleHistory.clearForward();
      }
      _syncShuffleHistoryState();
      final previousSong = state.queue[previousIndex];
      await playSong(
        previousSong,
        queue: state.queue,
        index: previousIndex,
        recordShuffleHistory: false,
        clearShuffleForwardHistory: false,
      );
      return;
    }

    final previousIndex = _getQueuePreviousIndex();
    if (previousIndex == null) return;
    final previousSong = state.queue[previousIndex];
    await playSong(previousSong, queue: state.queue, index: previousIndex);
  }

  /// 下一首
  /// 生成在线播放用的流参数（与 playSong 流式分支同一口径）：
  /// 需转码的格式 + 当前音质对应的码率上限（original 为 null）。
  ({String? format, int? maxBitRate}) _streamQualityFor(
    Song song,
    AudioQualityLevel quality,
  ) {
    final format = _needsTranscoding(song.suffix);
    final int? maxBitRate;
    if (format != null) {
      maxBitRate = quality == AudioQualityLevel.original
          ? null
          : (quality.maxBitRate ?? 320);
    } else if (quality == AudioQualityLevel.original) {
      maxBitRate = null;
    } else {
      maxBitRate = quality.maxBitRate;
    }
    return (format: format, maxBitRate: maxBitRate);
  }

  /// 预取「下一首」到内存（仅在离线缓存关闭时调用）。
  ///
  /// 任何失败都静默：预取只影响切歌速度，不影响可播性。
  Future<void> _prefetchUpcomingInMemory(
    Song? upcoming,
    AudioQualityLevel quality,
  ) async {
    if (upcoming == null || upcoming.isPreview) return;
    final q = _streamQualityFor(upcoming, quality);
    // prefetch=1:服务端按低优先级处理(转码池满直接 429),预取失败静默回退在线流。
    final url = _apiClient.getStreamUrl(
      upcoming.id,
      format: q.format,
      maxBitRate: q.maxBitRate,
      prefetch: true,
    );
    if (url.isEmpty) return;
    await _nextTrackMemoryPrefetch.start(
      dio: _apiClient.dio,
      songId: upcoming.id,
      qualityKey: OfflineCacheManager.qualityKey(
        format: q.format,
        maxBitRate: q.maxBitRate,
      ),
      url: url,
      expectedBytes: upcoming.size,
    );
  }

  /// 「下一首预取」是否已有可直接起播的整轨缓存。
  ///
  /// 返回本地 file URI 的条件：缓存存在、文件在盘、且缓存写入时的音质签名
  /// 与当前播放设置一致（[OfflineCacheManager.qualityKey]）。任一不满足返回 null，
  /// 调用方照常走在线流 —— 预取只是加速，绝不改变「能不能播」。
  Future<String?> _prefetchedFileUri(
    Song song,
    AudioQualityLevel quality,
  ) async {
    if (song.isPreview) return null;
    if (_ref.read(isOfflineProvider)) return null; // 离线分支已单独处理
    final cache = _ref.read(offlineCacheManagerProvider);
    await _ref.read(offlineCacheReadyProvider.future);
    final format = _needsTranscoding(song.suffix);
    final int? maxBitRate;
    if (format != null) {
      maxBitRate = quality == AudioQualityLevel.original
          ? null
          : (quality.maxBitRate ?? 320);
    } else if (quality == AudioQualityLevel.original) {
      maxBitRate = null;
    } else {
      maxBitRate = quality.maxBitRate;
    }
    final want = OfflineCacheManager.qualityKey(
      format: format,
      maxBitRate: maxBitRate,
    );
    if (cache.songMeta(song.id)?['qk'] != want) return null;
    final file = cache.songFile(song.id);
    if (file == null || !file.existsSync()) return null;
    return file.uri.toString();
  }

  /// 作废「下一首内存预取」：中止在途下载并释放已备字节。
  ///
  /// 供「流转发起瞬间」调用（本机被暂停后不再需要预取；也不等搬移请求返回，
  /// 慢网/重试时可能有数秒空窗）。预取只是加速，取消绝不影响正在播放的音频。
  void cancelNextTrackPrefetch() {
    _nextTrackMemoryPrefetch.reset();
  }

  @override
  Future<void> next() async {
    // 入口留痕(同 previous):"没点就切歌"是误触发主诉,先记变迁。
    _seekDbg(
      'next entry from=${state.currentSong?.id}@${state.currentIndex} '
      'hasNext=${state.hasNext} shuffle=${state.shuffleEnabled}',
    );
    if (!state.hasNext) return;

    if (state.shuffleEnabled) {
      final forcedIndex = _resolveForcedNextIndex();
      if (forcedIndex != null) {
        final forcedSong = state.queue[forcedIndex];
        _clearForcedNext();
        await playSong(
          forcedSong,
          queue: state.queue,
          index: forcedIndex,
          recordShuffleHistory: true,
          clearShuffleForwardHistory: true,
        );
        return;
      }
      _clearForcedNext();
      final forwardIndex = _takeLastValidForwardHistoryIndex();
      if (forwardIndex != null) {
        final currentEntry = _currentShuffleEntry(
          queue: state.queue,
          song: state.currentSong,
          index: state.currentIndex,
        );
        if (currentEntry != null) {
          _shuffleHistory.pushBack(currentEntry);
        }
        _syncShuffleHistoryState();
        final forwardSong = state.queue[forwardIndex];
        await playSong(
          forwardSong,
          queue: state.queue,
          index: forwardIndex,
          recordShuffleHistory: false,
          clearShuffleForwardHistory: false,
        );
        return;
      }
      // 服务端权威洗牌序列优先(2026-09-11 补齐 SPEC):沿序列推进 + 预跳
      // 已知死链(与顺序模式同一四态语义);拿不到序列(离线/未注册)才走
      // 下面的本地随机兜底 —— 离线行为不变。
      final srvIdx = await _pickServerShuffleNext();
      if (srvIdx != null && srvIdx != state.currentIndex) {
        final srvSong = state.queue[srvIdx];
        await playSong(
          srvSong,
          queue: state.queue,
          index: srvIdx,
          recordShuffleHistory: true,
          clearShuffleForwardHistory: true,
        );
        return;
      }
      // 尽量复用「歌曲就绪时提前算好」的下一首索引(与预缓存消费同一值,保证
      // 缓存的就是实际要播的下一首);未持有才临时抽随机。
      var nextIndex = _consumePrecomputedUpcomingIndex();
      if (nextIndex == null) {
        nextIndex = _getRandomIndexExcludingCurrent();
        if (nextIndex != null) {
          Logger.info('SHUFFLE RANDOM_FALLBACK idx=$nextIndex song=${state.queue[nextIndex].id} title=${state.queue[nextIndex].title}');
        }
      }
      if (nextIndex == null) return;
      final nextSong = state.queue[nextIndex];
      await playSong(
        nextSong,
        queue: state.queue,
        index: nextIndex,
        recordShuffleHistory: true,
        clearShuffleForwardHistory: true,
      );
      return;
    }

    // 顺序推进接入预跳过(§8.3):越过「明确的、未过期的不可播」的歌。
    // shuffle 模式不走这里(shuffle 分支在上方已 return)。
    final nextIndex = _skipKnownUnplayable(state.currentIndex + 1);
    if (nextIndex < state.queue.length) {
      final nextSong = state.queue[nextIndex];
      await playSong(nextSong, queue: state.queue, index: nextIndex);
      return;
    }

    // order(顺序播放):到末尾即停,不回绕 —— order 与 all 的唯一行为差异。
    if (state.playbackMode == PlaybackMode.order) return;

    // 回绕到首曲（单曲队列时等同于重播当前曲目）。
    if (state.queue.isNotEmpty) {
      await skipToQueueItem(0);
    }
  }

  /// 投屏时镜像**后端权威队列**到本地(不触发本地播放,本地在投屏期间保持暂停)。
  /// 迷你条/全屏/歌词/队列面板都读取 playerProvider,因此整队镜像让 UI 跟随设备
  /// 当前播放(对齐主项目前端:远端队列以后端快照为准,前端只镜像展示)。
  void syncQueueForCast(List<Map<String, dynamic>> items, int index) {
    if (!mounted) return;
    final songs = <Song>[];
    for (final it in items) {
      songs.add(castQueueItemToSong(it));
    }
    if (songs.isEmpty) return;
    final safeIndex = index.clamp(0, songs.length - 1);
    var current = songs[safeIndex];
    // 服务端队列项不带 starred(见 applyExternalStarred 注释:光靠队列轮询
    // 永远刷不到)。镜像重建 currentSong 时若 id 未变,继承原 currentSong 的
    // 红心,避免 toggleFavorite 的乐观 copyWith 被 ≤2s 的轮询镜像冲掉
    // (表现为「点红心秒变空心」);跨端同步仍由 WS song_starred 推送
    // (applyExternalStarred)负责。
    final prevSong = state.currentSong;
    if (prevSong != null &&
        prevSong.id == current.id &&
        prevSong.starred != current.starred) {
      current = current.copyWith(starred: prevSong.starred);
    }
    // 权威收藏态 enrichment:继承值只是「同 id 不被轮询冲掉」的兜底,投屏
    // 初进时镜像项 starred 恒 false,而服务端可能早已收藏 —— 以收藏列表
    // (starredProvider)为准校正 current。否则 toggleSongFavorite 的方向
    // 判定会把「已收藏」误判为「未收藏」,重复收藏请求被服务端拒绝后乐观
    // 更新被 catch 吞掉,红心永远点不亮(也取消不掉)。这同时修正初始显示
    // (服务端已收藏的歌进投屏态立即亮红心,不再「先空心」)。
    // 收藏列表由 playerProvider 主体的持久 ref.listen 养住并缓存
    // (cacheAuthoritativeStarred)——autoDispose 的 starredProvider 用
    // ref.read 取值读完即被回收,值永远为 null,故不能在这里现读。
    // 首次拉取未就绪(缓存为 null)时先不 enrich,列表到位后下一拍生效。
    final starredResult = _authoritativeStarred;
    if (starredResult != null) {
      var authoritative = false;
      for (final s in starredResult.songs) {
        if (s.id == current.id) {
          authoritative = true;
          break;
        }
      }
      if (current.starred != authoritative) {
        current = current.copyWith(starred: authoritative);
      }
    }
    final queueChanged = state.queue.length != songs.length ||
        (state.queue.isNotEmpty &&
            (state.queue.first.id != songs.first.id ||
                state.queue.last.id != songs.last.id));
    if (!queueChanged &&
        current.id == state.currentSong?.id &&
        current.starred == state.currentSong?.starred &&
        safeIndex == state.currentIndex) {
      return;
    }
    state = state.copyWith(
      queue: songs,
      currentIndex: safeIndex,
      currentSong: current,
      position: Duration.zero,
      duration: Duration.zero,
      bufferedPosition: Duration.zero,
    );
    // 投屏切歌后刷新系统播控中心的曲目信息（标题/艺人/封面），
    // 否则通知栏/锁屏会一直停留在直投开始的那一首。
    _updateMediaItem(current);
  }

  /// 回本机时恢复离开前保存的本地播放状态(见 CastPeerController.backToLocal)。
  /// 本机 just_audio 在离开时仅 pause(未卸载);恢复 currentSong 后如需续播
  /// 调用 [play] 直接 resume 当前加载源。
  void restoreStateForCast({
    required List<Song> queue,
    required int currentIndex,
    required Song? currentSong,
    required Duration position,
    required LoopMode loopMode,
    required bool shuffleEnabled,
    required bool isPlaying,
  }) {
    if (!mounted) return;
    final restoredIndex = currentIndex.clamp(
      -1,
      queue.isEmpty ? -1 : queue.length - 1,
    );
    final restoredSong =
        restoredIndex >= 0 && restoredIndex < queue.length
            ? queue[restoredIndex]
            : currentSong;
    state = state.copyWith(
      queue: queue,
      currentIndex: restoredIndex,
      currentSong: restoredSong,
      position: position,
      loopMode: loopMode,
      shuffleEnabled: shuffleEnabled,
      isPlaying: isPlaying,
    );
    if (isPlaying) {
      _startPlayback(fadeIn: false);
    }
  }

  /// 计算投屏模式下「下一首/上一首」的目标索引（按队列顺序并回绕）。
  /// 返回 null 表示队列为空或没有可切换目标。
  int? resolveCastNeighborIndex({required bool forward}) {
    final queue = state.queue;
    if (queue.isEmpty) return null;
    if (queue.length == 1) return state.currentIndex;
    final current = state.currentIndex.clamp(0, queue.length - 1);
    return forward
        ? (current + 1) % queue.length
        : (current - 1 + queue.length) % queue.length;
  }

  /// 跳转到指定位置
  Future<void> seek(Duration position) async {
    final player = _audioPlayer;
    final currentSongId = state.currentSong?.id;
    // 入口留痕:本地 seek 是"手指→本机"的最后一公里,静默早退(无源/无曲)时
    // 调用方只看到"拖了没反应"。打出来才能区分"没调到"和"调了没生效"。
    _seekDbg(
      'seek entry target=$position song=$currentSongId '
      'hasPlayer=${player != null} pos=${player?.position} state=${player?.processingState.name}',
    );
    if (player == null || currentSongId == null) return;

    final seekGeneration = ++_seekRequestGeneration;
    final playbackSession = _playDebugSession;
    bool isCurrentSeek() => _isSeekRequestCurrent(
      seekGeneration: seekGeneration,
      playbackSession: playbackSession,
      songId: currentSongId,
    );
    bool ownsSource() => _isPlaybackContextCurrent(
      session: playbackSession,
      songId: currentSongId,
    );
    final target = _normalizeSeekPosition(position);
    final canSeekNow = canSeekLoadedPlayerSource(
      processingState: player.processingState,
      loadedSourceSongId: _loadedSourceSongId,
      currentSongId: currentSongId,
    );
    _seekDbg(
      'seek request song=$currentSongId target=$target '
      'playerPos=${player.position} state=${player.processingState.name} '
      'canSeekNow=$canSeekNow loadedSource=$_loadedSourceSongId',
    );

    if (!canSeekNow) {
      _pendingSeekSongId = currentSongId;
      _pendingSeekPosition = target;
      _seekDbg('seek queued pendingSong=$_pendingSeekSongId pending=$target');
      if (mounted) {
        state = state.copyWith(position: target);
      }
      return;
    }

    _activeSeekGeneration = seekGeneration;
    _activeSeekSongId = currentSongId;

    // 可立即 seek 时，先把 UI 锚定到目标位置，避免等待底层回调期间回退到旧进度。
    if (mounted) {
      state = state.copyWith(position: target);
    }

    _clearPendingSeek();
    try {
      await _seekWithFallback(
        target,
        songId: currentSongId,
        isCurrentSeek: isCurrentSeek,
        ownsSource: ownsSource,
      );
      if (isCurrentSeek() && mounted) {
        state = state.copyWith(position: target);
        _syncSmtc();
      }
    } finally {
      _releaseSeekAnchor(seekGeneration);
      _schedulePendingSeekIfReady();
    }
  }

  /// 跳转到队列中的指定歌曲
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= state.queue.length) return;

    final song = state.queue[index];
    await playSong(song, queue: state.queue, index: index);
  }

  /// 播放失败后刷新全部线路，确认是否存在可用线路
  Future<bool> _refreshRoutesAndCheckAvailability() async {
    try {
      final pool = _ref.read(addressPoolProvider);
      final active = await pool.probeAll();
      if (active?.status == ServerAddressStatus.ok) return true;
      return pool.addresses.any((a) => a.status == ServerAddressStatus.ok);
    } catch (e) {
      Logger.warn('Failed to refresh routes after playback error', e);
      return false;
    }
  }

  /// 当前播放模式(四态**权威值**)。
  ///
  /// ⚠️ 不能从 (loopMode, shuffleEnabled) 派生 —— order 与 all 的底层组合
  /// 完全相同(LoopMode.off + shuffle off),派生必然丢失「播完即停 vs 回绕」
  /// 这个维度。权威值随 setPlaybackMode 写入 state.playbackMode。
  PlaybackMode get playbackMode => state.playbackMode;

  /// 设置四态播放模式(order/all/one/shuffle)。
  /// 底层(just_audio)模式下发的**串行链**。
  ///
  /// 快速连点切模式时会连续下发 setLoopMode / setShuffleModeEnabled；若让它们并发，
  /// 先发的有一次可能**后完成**，把最终落地状态覆盖成上一个模式 —— 用户看到的就是
  /// 「切了之后又回退」。这里按点击顺序串起来，保证最后一次点击赢。
  Future<void> _modeApplyChain = Future<void>.value();

  @override
  Future<void> setPlaybackMode(PlaybackMode mode, {bool persist = true}) async {
    // ==================== ① 状态乐观先行 ====================
    // cyclePlaybackMode 是**基于当前 playbackMode 算下一档**的。原先 state 要等
    // 两个 await(底层播放器)之后才更新，于是快速连点时会连着读到同一个旧值，
    // 每次都算成同一档 —— 表现为「点了几下只在原地打转 / 切了又回退」。
    // 先落状态，下一档才有正确的基准。
    if (mounted) {
      state = state.copyWith(
        // order 与 all 底层同为 LoopMode.off（避免底层播放器在单音源下自动回放
        // 当前曲目）；两者的差异 —— order 到末尾停止、all 回绕 —— 由外层
        // next/_onSongCompleted 按 playbackMode 分支实现，底层无法表达。
        loopMode: mode == PlaybackMode.one ? LoopMode.one : LoopMode.off,
        shuffleEnabled: mode == PlaybackMode.shuffle,
        playbackMode: mode,
        shuffleHistoryCount: 0,
      );
    }
    _resetShuffleHistory();

    // ==================== ② 底层下发串行化 ====================
    _modeApplyChain = _modeApplyChain
        .then((_) async {
          switch (mode) {
            case PlaybackMode.order:
            case PlaybackMode.all:
              await _audioPlayer?.setShuffleModeEnabled(false);
              await _audioPlayer?.setLoopMode(LoopMode.off);
              break;
            case PlaybackMode.one:
              await _audioPlayer?.setShuffleModeEnabled(false);
              await _audioPlayer?.setLoopMode(LoopMode.one);
              break;
            case PlaybackMode.shuffle:
              // 队列是手动切歌而非播放器内建列表。
              // 在随机模式使用 LoopMode.off，避免底层播放器自动重放当前单曲。
              await _audioPlayer?.setLoopMode(LoopMode.off);
              await _audioPlayer?.setShuffleModeEnabled(true);
              break;
          }
        })
        .catchError((Object e) {
          Logger.warnWithTag(_playerLogTag, 'apply playback mode failed', e);
        });

    if (persist) {
      await _persistPlaybackMode(mode);
    }
  }

  /// 循环切换四态播放模式(shuffle 折进循环,与服务端播放模式模型一致):
  /// 顺序 -> 列表循环 -> 单曲循环 -> 随机 -> 顺序
  Future<void> cyclePlaybackMode() async {
    final nextMode = switch (playbackMode) {
      PlaybackMode.order => PlaybackMode.all,
      PlaybackMode.all => PlaybackMode.one,
      PlaybackMode.one => PlaybackMode.shuffle,
      PlaybackMode.shuffle => PlaybackMode.order,
    };
    await setPlaybackMode(nextMode);
  }

  Future<void> _restorePlaybackMode() async {
    try {
      final storedMode = await LocalStorage.getPlaybackMode();
      final mode = PlaybackMode.values.firstWhere(
        (item) => item.name == storedMode,
        orElse: () => PlaybackMode.all,
      );
      await setPlaybackMode(mode, persist: false);
      Logger.infoWithTag(_playerLogTag, 'playback mode restored: ' + mode.name);
    } catch (e) {
      Logger.warnWithTag(_playerLogTag, 'failed to restore playback mode', e);
    }
  }

  Future<void> _persistPlaybackMode(PlaybackMode mode) async {
    try {
      await LocalStorage.setPlaybackMode(mode.name);
    } catch (e) {
      Logger.warnWithTag(
        _playerLogTag,
        'failed to persist playback mode: ${mode.name}',
        e,
      );
    }
  }



  /// 添加到队列末尾
  void addToQueue(Song song) {
    final newQueue = [...state.queue, song];
    state = state.copyWith(queue: newQueue);
  }

  /// 添加多首到队列
  void addAllToQueue(List<Song> songs) {
    final newQueue = [...state.queue, ...songs];
    state = state.copyWith(queue: newQueue);
  }

  /// 添加到下一曲位置
  Future<void> playNext(Song song) async {
    if (state.queue.isEmpty || state.currentSong == null) {
      await playSong(song, queue: [song], index: 0);
      return;
    }

    final newQueue = [...state.queue];
    final insertIndex = (state.currentIndex + 1).clamp(0, newQueue.length);
    newQueue.insert(insertIndex, song);
    state = state.copyWith(queue: newQueue);
    _forcedNextSongId = song.id;
    _forcedNextIndex = insertIndex;
  }

  /// 清空队列
  /// [keepCurrent] 仅对**本地清空按钮**保持历史语义(保留正在播的一首,只清后续);
  /// 远端遥控跟随(服务端权威队列已清空)必须传 false 全清+停止,否则当前歌会
  /// 被保留并被 _watchLocalQueue 镜像回服务端,把权威队列顶回 1 首。
  Future<void> clearQueue({bool keepCurrent = true}) async {
    _clearForcedNext();
    _resetShuffleHistory();
    // 队列已清空：下一首内存预取作废（不占内存，也不再空拉带宽）。
    _nextTrackMemoryPrefetch.reset();

    final currentSong = state.currentSong;
    if (keepCurrent && currentSong != null) {
      // 保留当前正在播放/暂停的歌曲，仅清空后续队列。
      state = state.copyWith(
        queue: [currentSong],
        currentIndex: 0,
        shuffleHistoryCount: 0,
      );
      return;
    }

    await _audioPlayer?.stop();
    await _audioHandler?.stop();
    _invalidateLoadedSource(reason: 'queue_cleared');
    _invalidateSeekRequests();
    // ⚠️ currentSong / currentQuality / playbackSource 必须走**显式清除开关**：
    // copyWith 里传 null 等于「未指定」，清不掉（曾经就是这里静默失败 ——
    // 队列空、歌还在，迷你条继续显示歌名与本曲进度，点播放还能续播）。
    // bufferedPosition 同属「已加载源的残留」，一并归零。
    state = state.copyWith(
      clearCurrentSong: true,
      clearPlaybackMeta: true,
      clearBufferedPosition: true,
      queue: const [],
      currentIndex: 0,
      shuffleHistoryCount: 0,
      isPlaying: false,
      processingState: ProcessingState.idle,
      position: Duration.zero,
      duration: Duration.zero,
      currentBitRateKbps: 0,
    );
    _finishSessionTeardown();
  }

  /// 「整份会话归零」的统一收尾：清掉**跨 provider 的残留**并立刻落盘。
  ///
  /// 调用方负责把 `state` 归零（当前曲 / 队列 / 进度 / 元数据），本方法只管
  /// 两件 state 之外的残留 —— 正是上一轮修复漏掉、导致「队列清空了但客户端
  /// 还留着孤儿状态」的部分：
  ///
  /// 1. **队列来源**（[queueOriginProvider]）：歌单 / 专辑 / 首页列表页封面上的
  ///    「正在播放」指示由它驱动。会话都归零了它还挂着，那首已停的歌在列表里
  ///    继续亮着 —— 与「Mini 播放器还显示歌名」是同一类残留。
  /// 2. **立刻落盘**（不走 5s 防抖）：销毁 / 清空是用户主动终结一次会话。
  ///    默认落盘有 5 秒防抖，若此刻退出或被强杀，磁盘上留着的仍是清空前的
  ///    旧会话 → 下次启动把已销毁的歌复活，看起来「销毁根本没生效」。
  void _finishSessionTeardown() {
    sessionPersister.bumpSessionGeneration();
    _ref.read(queueOriginProvider.notifier).state = null;
    sessionPersister.schedulePersist(immediate: true);
  }

  /// 从队列移除
  void removeFromQueue(int index) {
    if (index < 0 || index >= state.queue.length) return;

    _clearForcedNext();
    _resetShuffleHistory();

    final newQueue = [...state.queue];
    newQueue.removeAt(index);

    // 如果移除的是当前播放的歌曲
    if (index == state.currentIndex) {
      // 停止播放
      _audioPlayer?.stop();
      _audioHandler?.stop();
      _invalidateLoadedSource(reason: 'current_queue_item_removed');
      _invalidateSeekRequests();
      // 与 clearQueue 同一口径：当前曲被移除 = 本会话无曲，整份播放态归零。
      // 同走显式清除开关（copyWith 传 null 清不掉，见 [PlayerState.copyWith]）。
      state = state.copyWith(
        clearCurrentSong: true,
        clearPlaybackMeta: true,
        clearBufferedPosition: true,
        queue: newQueue,
        currentIndex: 0,
        shuffleHistoryCount: 0,
        currentBitRateKbps: 0,
        isPlaying: false,
        processingState: ProcessingState.idle,
        position: Duration.zero,
        duration: Duration.zero,
      );
      // 与 clearQueue 同一收尾：来源清空 + 立刻落盘（当前曲被移除 = 本会话无曲，
      // 残留的「正在播放」指示与旧会话文件同样要一起清掉）。
      _finishSessionTeardown();
    } else {
      // 调整当前索引
      final newIndex = index < state.currentIndex
          ? state.currentIndex - 1
          : state.currentIndex;
      state = state.copyWith(
        queue: newQueue,
        currentIndex: newIndex,
        shuffleHistoryCount: 0,
      );
    }
  }

  /// 歌曲播放完成
  Future<void> _onSongCompleted(String completedSongId) async {
    if (state.currentSong?.id != completedSongId) return;

    // 不阻塞切歌流程，避免完成态停留过久导致竞态。
    if (state.currentSong?.isPreview != true) {
      unawaited(_scrobble(completedSongId, submission: true));
    }

    // 随机模式优先：从队列中随机到下一首，不走 loopMode 分支。
    if (state.shuffleEnabled) {
      if (state.queue.isNotEmpty) {
        _seekDbg('completed -> shuffle next song=$completedSongId');
        await next();
      }
      return;
    }

    // 根据循环模式决定下一步
    if (state.loopMode == LoopMode.one) {
      // 单曲循环
      _seekDbg('completed -> repeat one song=$completedSongId');
      await seek(Duration.zero);
      if (state.currentSong?.id == completedSongId) {
        _startPlayback(fadeIn: false);
      }
    } else if (state.playbackMode == PlaybackMode.order) {
      // 顺序播放(order):队列播完即停,不回绕 —— 这是 order 与 all 的
      // 唯一行为差异,守卫测试锁定。
      final atEnd = state.currentIndex >= state.queue.length - 1;
      _seekDbg('completed -> order ' + (atEnd ? 'stop(playlist end)' : 'next') + ' song=' + completedSongId);
      if (atEnd) return;
      await next();
    } else if (state.hasNext) {
      // 播放下一首
      _seekDbg('completed -> sequential next song=$completedSongId');
      await next();
    }
  }

  /// 上报播放记录（Scrobble）
  ///
  /// 学习音频不写音乐播放历史（与网页端一致：`kind=study` 只走学习进度上报），
  /// 否则「最近播放/听歌统计」会被课件音频污染。
  Future<void> _scrobble(String songId, {required bool submission}) {
    final current = state.currentSong;
    if (current != null && current.id == songId && current.isStudy) {
      return Future<void>.value();
    }
    return _favoriteHandler.scrobble(songId, submission: submission);
  }

  /// 切换当前歌曲的收藏状态
  Future<void> toggleFavorite() async {
    final currentSong = state.currentSong;
    if (currentSong == null) return;
    await toggleSongFavorite(currentSong);
  }

  /// 切换指定歌曲的收藏状态
  Future<bool?> toggleSongFavorite(Song song) async {
    final newStarred = await _favoriteHandler.toggleSongFavorite(
      song: song,
      currentSong: state.currentSong,
      queue: state.queue,
    );
    if (newStarred == null) return null;

    final updatedQueue = _favoriteHandler.updateQueueStarred(
      state.queue,
      song.id,
      newStarred,
    );
    final currentSong = state.currentSong;
    final updatedCurrentSong = currentSong != null && currentSong.id == song.id
        ? currentSong.copyWith(starred: newStarred)
        : currentSong;

    state = state.copyWith(
      currentSong: updatedCurrentSong,
      queue: updatedQueue,
    );
    // 通知栏心形跟着亮/灭：当前曲被收藏时才有可对齐的图标状态。
    if (updatedCurrentSong != null && updatedCurrentSong.id == song.id) {
      _audioHandler?.setFavoriteState(newStarred);
    }
    _favoriteHandler.invalidateFavoriteProviders(albumId: song.albumId);
    return newStarred;
  }

  /// 套用「外部改的收藏状态」(来自服务端 WS `song_starred` 推送)。
  ///
  /// 场景:用户在 Web 端点红心,同账号的其它播放端(Windows / 安卓客户端、别的
  /// 标签页)应同步亮起。本端的 `Song.starred` 是入队时的快照,而服务端队列项
  /// 不带 starred,光靠队列轮询永远刷不到 —— 必须由这条推送驱动。
  ///
  /// 与 [toggleSongFavorite] 的区别:不改服务端(状态是别人改的),也不写回本地
  /// 仓库,只把当前镜像里的那份数据对齐 + 让收藏相关的 provider 失效重取。
  void applyExternalStarred(String songId, bool starred) {
    if (songId.isEmpty) return;
    final currentSong = state.currentSong;
    final queueHasIt = state.queue.any((s) => s.id == songId);
    if (!queueHasIt && (currentSong == null || currentSong.id != songId)) {
      // 与当前镜像无关(收藏的是别的歌)→ 只失效 provider,不动播放状态。
      _favoriteHandler.invalidateFavoriteProviders();
      return;
    }
    final updatedQueue = _favoriteHandler.updateQueueStarred(
      state.queue,
      songId,
      starred,
    );
    final updatedCurrentSong = currentSong != null && currentSong.id == songId
        ? currentSong.copyWith(starred: starred)
        : currentSong;
    state = state.copyWith(
      currentSong: updatedCurrentSong,
      queue: updatedQueue,
    );
    // 别的端点了红心：通知栏心形也要同步亮/灭。
    if (currentSong != null && currentSong.id == songId) {
      _audioHandler?.setFavoriteState(starred);
    }
    _favoriteHandler.invalidateFavoriteProviders(albumId: updatedCurrentSong?.albumId);
  }

  Future<void> refreshSongMetadata(String songId) async {
    if (songId.trim().isEmpty) return;

    try {
      final fullSong = await _musicRepository.getSong(songId);
      if (fullSong == null) return;

      final currentSong = state.currentSong;
      final updatedQueue = List<Song>.from(state.queue);
      var queueChanged = false;
      for (var i = 0; i < updatedQueue.length; i++) {
        if (updatedQueue[i].id != songId) continue;
        updatedQueue[i] = fullSong;
        queueChanged = true;
      }

      if (currentSong != null && currentSong.id == songId) {
        state = state.copyWith(
          currentSong: fullSong,
          queue: queueChanged ? updatedQueue : state.queue,
        );
        _updateMediaItem(fullSong);
        return;
      }

      if (queueChanged) {
        state = state.copyWith(queue: updatedQueue);
      }
    } catch (e) {
      Logger.warnWithTag(_playerLogTag, 'failed to refresh song metadata', e);
    }
  }



  void _seekDbg(String message) {
    Logger.info('[SEEKDBG] $message');
  }

  void _playDbg(String message) {
    Logger.infoWithTag(_playDbgTag, message);
  }

  String _summarizeStreamUrl(String? url) {
    if (url == null || url.isEmpty) return 'none';
    try {
      final uri = Uri.parse(url);
      final host = uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
      final q = uri.queryParameters;
      final id = q['id'] ?? '-';
      final format = q['format'] ?? '-';
      final maxBitRate = q['maxBitRate'] ?? '-';
      final timeOffset = q['timeOffset'] ?? '-';
      return '${uri.scheme}://$host${uri.path} '
          'id=$id format=$format maxBitRate=$maxBitRate timeOffset=$timeOffset';
    } catch (_) {
      return 'invalid_url';
    }
  }

  // ── 生命周期（ADR-2 阶段 3c：同步通知基类 → Notifier）──────────────────
  //
  // `NotifierProvider` 在 `ref.invalidate` / 容器销毁时**复用同一个 notifier
  // 实例**，只重跑 `build()`；riverpod 会在重跑 build 之前先调用上一轮用
  // `ref.onDispose` 注册的回调。因此逐 run 资源一律在这里重建、清理一律挂
  // onDispose —— 等价于旧模型「换实例 → 旧实例 dispose()」的时序。
  //
  // ⚠️ 为什么不能沿用旧写法把初始化放在构造函数里：构造函数在 `Notifier` 里只
  // 跑一次，invalidate 之后不会重跑；旧 run 的播放器 / 订阅 / 定时器会残留，
  // 旧 run 的在途异步回调还会写脏新 run 的 state。这正是上次整体回滚的那个坑。
  @override
  PlayerState build() {
    // 1) 世代令牌自增：作废上一轮所有在途异步流程。`_playDebugSession` 是全库
    //    异步流程统一用来判活的令牌（起流 / 转码重试 / 元数据补齐等），这里再
    //    自增一次即可复用同一套守卫，无需另造一套。
    _runGeneration += 1;
    final generation = _runGeneration;
    _playDebugSession += 1;
    _mounted = true;
    _tearingDown = false;

    // 逐 run 起始状态与镜像：镜像让拆卸期的读值（退出落盘）不触达元素，
    // 见 [_tearingDown] / [_stateMirror] 的注释。
    final initial = PlayerState();
    _stateMirror = initial;

    // 2) 逐 run 资源建立（等价旧构造期副作用）。
    sessionPersister = PlaybackSessionPersister(this);
    _favoriteHandler = FavoriteScrobbleHandler(ref);

    // 3) 清理统一挂 onDispose。riverpod 在重跑 build 前会先跑这里注册的回调，
    //    所以 _teardownRun 一定先于下一轮 build 执行 —— 旧 run 资源先收干净。
    //    注意顺序：`_tearingDown` 必须在 _teardownRun 之前置真、在 `_mounted`
    //    置假之后复位 —— 前置真是为了让拆卸期的 state 读值走镜像（否则 flush
    //    重入 build → onDispose 表并发修改，invalidate 直接抛）；后复位是为了
    //    让「已拆卸」窗口（_mounted=false）继续按旧契约抛 used-after-dispose。
    //    `_mounted` 必须在 _teardownRun 跑完之后才置假，因为拆卸期 persister
    //    仍要读 host.state 完成最后一次落盘。
    ref.onDispose(() {
      _tearingDown = true;
      _teardownRun();
      _mounted = false;
      _tearingDown = false;
    });

    // 4) 权威收藏列表的持久监听：旧模型注册在 provider 主体里，迁移后必须放进
    //    build()，否则 invalidate 重跑时这条监听不会重建 —— 连带着 autoDispose
    //    的 starredProvider 也没人「养住」，valueOrNull 又变回永远 null。
    ref.listen<AsyncValue<StarredResult>>(
      starredProvider,
      (prev, next) => cacheAuthoritativeStarred(next.valueOrNull),
      fireImmediately: true,
    );

    // 5) 逐 run 启动连接重试监听与播放器初始化（_init 是异步的，不 await，
    //    与旧构造函数里 `_init()` 的 fire-and-forget 语义一致）。
    _initConnectivityRetryHandling(generation);
    _init(generation);

    // 6) b54a：首次真实连通 → 触发一次播放会话重恢复（服务端快照补拉比对）。
    //    监听的是 [AddressPool] 的首连回调而不是任何 provider：
    //    `sessionEverConnectedProvider` 是快照 Provider，`_everProbedOk` 翻真
    //    时不会重建/通知；持久化恢复的地址自带上次的 `status = ok`（stale），
    //    真实首连成功时 `_setActiveAddress` 判 `changed == false` 也不回调 ——
    //    只有 AddressPool 首连回调是可靠的事件源。回调里同步触发，天然早于/
    //    独立于首页区块的 ConnectionGate 重拉，播放控制因此成为「连接建立后」
    //    最优先加载的内容。once / 代际 / 用户操作保护守卫都在 persister 内
    //    （[PlaybackSessionPersister.restoreServerSnapshotAfterReconnect]）。
    final AddressPool? everConnectedPool = _tryReadEverConnectedPool();
    if (everConnectedPool != null) {
      void onFirstRealConnect() {
        if (!_isRunCurrent(generation)) return;
        unawaited(sessionPersister.restoreServerSnapshotAfterReconnect());
      }

      everConnectedPool.addOnSessionEverConnected(onFirstRealConnect);
      ref.onDispose(() {
        everConnectedPool.removeOnSessionEverConnected(onFirstRealConnect);
      });
    }

    return initial;
  }

  /// b54a：读地址池（首连回调注册用）。地址池不可用（极端时序/测试容器）
  /// 时返回 null，首连重恢复退化为「无触发」，不拖垮播放器启动。
  AddressPool? _tryReadEverConnectedPool() {
    try {
      return _ref.read(addressPoolProvider);
    } catch (e) {
      Logger.debugWithTag(_playerLogTag, 'address pool unavailable', e);
      return null;
    }
  }

  /// 逐 run 拆卸：等价旧 `同步通知基类.dispose()` 的清理集合。
  ///
  /// 顺序与旧 dispose() 对齐（先停落盘 / 轮询 / 淡入淡出，再收音频与系统资源），
  /// 并额外做两件 Notifier 复用实例后才需要的事：
  ///   * 显式 cancel `_playerSubscriptions`（旧模型靠换实例天然断流）；
  ///   * 标记 persister 作废（`sessionPersister.dispose()`），阻断旧 run 残留在
  ///     恢复异步尾巴上的流程写回新 run。
  void _teardownRun() {
    debugRunTeardownCount += 1;
    _nativePlayerRebuiltForStuck = false;
    // 先把「正在写」的那一轮结束前的状态补写一次（与旧 dispose 一致）。
    sessionPersister.cancelPersistTimer();
    _volumePersistTimer?.cancel();
    _volumePersistTimer = null;
    unawaited(sessionPersister.persistPlaybackSession());
    // 立刻标死本协作者：若它的恢复流程还挂在异步 await 上，醒来即早退，
    // 不会再 playSong / schedulePersist 往新 run 的 state 写脏数据。
    sessionPersister.dispose();
    stopPositionPolling();
    _cancelFade();
    _networkTypeSubscription?.cancel();
    _networkTypeSubscription = null;
    _smtc?.dispose();
    _smtc = null;
    // 显式取消逐 run 的 just_audio 流订阅：只靠 player.dispose() 不够（它是
    // 异步的，且自己会补发一次 playing=false），残余事件仍会写进下一轮 state。
    for (final sub in _playerSubscriptions) {
      unawaited(sub.cancel());
    }
    _playerSubscriptions.clear();
    // 收掉本轮播放器与 AudioHandler（避免上一轮实例悬空 / 抢设备）。
    _audioPlayer?.dispose();
    _audioPlayer = null;
    _audioHandler?.stop();
    _audioHandler = null;
  }

  /// 退出/关闭瞬间立即落盘播放状态(播放会话 + 音量),不等待防抖 Timer。
  ///
  /// Windows 托盘「退出」先回调本方法,落盘完成后再调 native quit 真正结束
  /// 进程 —— 因为直接结束进程时 Dart 的 dispose 不执行,防抖 Timer 也来不及
  /// 触发,最近一次进度/音量会丢失(shared_preferences 还可能被写坏)。
  Future<void> persistPlaybackStateNow() async {
    sessionPersister.cancelPersistTimer();
    _volumePersistTimer?.cancel();
    _volumePersistTimer = null;
    // 先把「正在写」的那一轮等掉。不等的话本次写会被当作并发写跳过
    // （见 persistPlaybackSession 的脏标记逻辑只在进程还活着时才补得回来，
    // 而这里正是进程即将结束的时刻）→ 磁盘上留的是**上一轮**的状态，
    // 清空/销毁后的空会话丢失，重启即复活。
    await sessionPersister.awaitInFlightPersist();
    try {
      await sessionPersister.persistPlaybackSession();
    } catch (e) {
      Logger.warnWithTag(
        _playerLogTag,
        'exit persist playback session failed',
        e,
      );
    }
    try {
      await LocalStorage.setPlayerVolume(state.volume);
    } catch (e) {
      Logger.warnWithTag(_playerLogTag, 'exit persist volume failed', e);
    }
  }
}

/// 具体实现：所有内部职责 mixin 在此组装。
class _PlayerNotifierImpl extends PlayerNotifier
    with
        PlayerStreamSourceInternals,
        PlayerPlaybackInternals,
        PlayerCrossfadeInternals,
        PlayerShuffleQueueInternals,
        PlayerSeekInternals,
        PlaybackPositionPollingDriver {
  /// 原生音频引擎死锁兜底：重建 AudioPlayer 实例（看门狗 idle 档连续 reload
  /// 无效后调用一次）。
  ///
  /// Windows(media_kit/libmpv) 拿到非法响应（HTTP 200 + 非音频 JSON、反代 502
  /// HTML 等）后可能停在 idle 且 `setUrl` 的 Future 永不终态；此后对同一
  /// AudioPlayer 实例的 reload 全部失效（native 通道不再发 HTTP 请求），
  /// 导致「歌名在走、位置恒 0、0 次拉流」的假播放。只有换一个全新的
  /// AudioPlayer 实例才能打破 native 死锁。
  ///
  /// 仅桌面独立引擎模式启用：移动端的 audio_service 持有 handler.audioPlayer，
  /// 重建会与 handler 脱钩；且该死锁形态只在 Windows(media_kit) 实测出现。
  /// 旧实例的 dispose 在 native 死锁时也可能永不返回，故 fire-and-forget。
  @override
  Future<bool> rebuildAudioPlayerForStuckStream() async {
    if (!_isDesktopPlatform || _audioHandler != null) return false;
    if (_nativePlayerRebuiltForStuck) return false;
    final generation = _runGeneration;
    if (!_isRunCurrent(generation)) return false;
    _nativePlayerRebuiltForStuck = true;

    playDbg('native_player_rebuild begin — previous AudioPlayer stuck in idle');
    // 旧实例的 dispose 不能 await：native 死锁时它可能同样永不返回。
    stopPositionPolling();
    for (final sub in _playerSubscriptions) {
      unawaited(sub.cancel());
    }
    _playerSubscriptions.clear();
    final oldPlayer = _audioPlayer;
    _audioPlayer = null;
    if (oldPlayer != null) unawaited(oldPlayer.dispose());

    // 让旧在途 _replaceLoadedSource 的收尾/finally 全部作废，防止旧加载
    // 的标记或回调污染新实例。
    _sourceGeneration += 1;
    _loadedSourceSongId = null;
    _streamLoadInFlightGeneration = null;
    _streamLoadInFlightSongId = null;
    _streamLoadInFlightSinceMs = null;

    final freshPlayer = AudioPlayer(
      audioLoadConfiguration: kAudioLoadConfiguration,
    );
    _audioPlayer = freshPlayer;
    await _wirePlayer(freshPlayer, generation, restoreSession: false);
    if (!_isRunCurrent(generation)) return false;
    playDbg(
      'native_player_rebuild done: fresh AudioPlayer wired, '
      'sourceGeneration=$_sourceGeneration',
    );
    return true;
  }

  // 无状态构造：`NotifierProvider` 收零参工厂 `_PlayerNotifierImpl.new`，逐 run
  // 的初始化已全部下沉到基类 `build()`（见上方「生命周期」一节）。
}
