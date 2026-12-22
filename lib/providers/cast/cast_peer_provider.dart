import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/network/address_pool.dart';
import 'package:musicflow_client/core/services/android_platform_info.dart';
import 'package:musicflow_client/core/utils/boot_trace.dart';
import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/data/models/peer.dart';
export 'package:musicflow_client/providers/cast/cast_peer_state.dart';
import 'package:musicflow_client/providers/cast/cast_peer_policy.dart';
import 'package:musicflow_client/providers/cast/cast_peer_state.dart';
import 'package:musicflow_client/providers/cast/dlna_cast_permissions.dart';
import 'package:musicflow_client/providers/cast/peer_remote_control_provider.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/sources/local_storage.dart';
import 'package:musicflow_client/data/sources/subsonic_api_client.dart';
import 'package:musicflow_client/providers/api/api_provider.dart';
import 'package:musicflow_client/providers/api/connection_gate.dart';
import 'package:musicflow_client/providers/ui/app_visibility_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';

part 'cast_peer_discovery.dart';
part 'cast_peer_session.dart';
part 'cast_peer_queue.dart';

/// 「流转播放」控制器 —— 对齐主项目前端 stores/player.ts 的 peer 机制:
/// - 面板列出 `GET /rest/api/v1/peers`(本机 + DLNA/AirPlay/群组);
/// - **流转播放 = 纯 UI 控制目标切换**(对齐前端 switchPeer):只改控制目标,
///   不推本地队列、不自动投屏;此后客户端是后端的**远程遥控器** —— 点歌/专辑/歌单
///   走 [playQueueOnPeer]/[playSongOnPeer] 命令**后端**在所选设备播放,播放控件
///   直接作用于该设备;
/// - 本机模式 = 现有 just_audio 播放(播放本身不经过后端);但**队列会镜像到服务端**
///   本端那一行(见「本机队列上报」),服务端预探测因此也能替本机链路预扫坏源,
///   且同账号多个播放端互不覆盖。离开本机时保存本地状态快照,回本机时恢复。
///
/// 注意:后端权限为「非 admin 仅能控制自己的 `local:<uid>`」;普通账号面板只会
/// 出现本机条目,属预期表现。
///
/// 完成项(对齐 SPEC §3.5):
/// 1. 注册与保活:登录后 POST /peers/register + 每 30s heartbeat(registerAndHeartbeat)。
/// 2. 回本机语义:backToLocal=仅切换控制目标+恢复本地快照(远端继续播);stopCasting=停止设备+deactivate。
/// 3. 播放模式同步:setPlayMode/cyclePlayMode 下发,轮询回读后端 playMode。
/// 4. 投屏中加歌/点歌:enqueueSongs / jumpTo / playQueueOnPeer / playSongOnPeer。
/// 5. 队列编辑:removeQueueItem / reorderQueue(投屏队列面板)。
/// 6. 平滑进度:2s 轮询(失败退避至 8s,判定离线后改 3s 固定快重试)+ 桌面 500ms /
///    手机 250ms 插值 tick。
/// 7. 离线/被移除:连续 3 次轮询失败**只置 offline 标记**(设备状态原样保留,断网期间
///    按最后一次已知状态继续外推),恢复后第一拍强制全量重拉队列;切回/移除时停止定时器。
/// 8. 静音:setMuted 下发 /mute。
/// 9. 群组/AirPlay 差异化:switcher 按 kind 区分图标/标签(群组/离线)。
/// 10. 投屏失败:queue/play 失败返回 false,保持本机,不产生脏状态。
/// 11. 本机队列上报 + 自动注册:队列/游标/模式变化防抖镜像到服务端本端那一行
///     (每端一个临时端 ID,服务端隔离;投屏中不上报);未注册成功时心跳周期内
///     自动补注册(服务端重启/断线重连后无需用户操作)。

/// 队列传输超时预算（**随队列规模缩放**）。
///
/// 为什么必须缩放：
/// - 后端 `POST /v1/peers/:id/queue/play` 是**同步语义**——落库整队后还要等设备
///   Stop→SetAVTransportURI→Play 完成才返回（内含最长 ~5s 的 GENA 乐观窗口）；
/// - 再叠加 MB 级 JSON 的上传/下载：单条 queue item ≈ 400B，5000 首 ≈ 2MB，
///   手机 WiFi 上行抖动时单是传完 body 就可能几十秒；
/// - Windows 有线网低延迟所以历史固定 8s 无感，安卓弱网下必然先超时。
///
/// 公式：10s 基线 + 每首 30ms，封顶 180s（≈5600 首触顶）。
/// 5000 首 ≈ 160s / 2MB，等效传输门槛仅 ~12KB/s，正常局域网不可能触顶。
///
/// 注意：只放宽 `Future.timeout()` 无效——Dio 全局 receiveTimeout/sendTimeout
/// 是 30s，会先于外层 Future 触发。调用方必须把本预算**同时**传给
/// `postRaw/getRaw` 的 `receiveTimeout`。
Duration queueTransferBudget(int itemCount) =>
    Duration(milliseconds: (10000 + itemCount * 30).clamp(10000, 180000));

/// 拉取队列快照时的保守预算（规模未知，按最坏 5000 首量级给）。
const Duration kQueueFetchBudget = Duration(seconds: 60);

/// （「命令影子」保护窗口常量 `kCommandShadowWindowMs` 已随判定逻辑一并外提到
/// `cast_peer_policy.dart`，见 [kCommandShadowWindowMs]。）

/// 「鉴权被拒」(HTTP 401)后的抑制窗口。
///
/// 真 401(token 过期 / 服务端 JWT 密钥轮换)重试注定同样被拒,而心跳每 30s 都会
/// 补注册一次 —— 不抑制就会把服务端日志刷满「认证失败」。窗口内停止补注册与心跳,
/// 只留一条 warn;用户重新登录(registerAndHeartbeat)会立即解除。
const Duration kAuthRejectedCooldown = Duration(minutes: 5);

/// 连续轮询失败到第几拍，判定「这台设备现在连不上」（置 `offline`）。
///
/// 注意它**只用来打标**，绝不改写设备状态 —— 旧实现在这里把 `status` 整份
/// 清成 `const PeerStatus()`，把「这次没请求到」当成「设备已经停了」，于是
/// 进度条、歌词、歌名三条线同时冻死（详见 [_handlePollFailure] 的注释）。
const int kPeerOfflineFailureThreshold = 3;

/// 离线（连不上）期间的固定重试间隔。
///
/// 为什么不沿用指数退避（2→4→8→15s）：用户从后台切回前台的第一个动作就是看
/// 通知栏，若正撞上 15s 的退避空窗，要干等十几秒才接上真值，观感就是「回前台
/// 也不动」。断网期间每拍只有两个小请求（status + queue?size=1），3s 一拍
/// 的开销可忽略，换来的是「网络一回来立刻接上」。
const Duration kPeerOfflinePollInterval = Duration(seconds: 3);

/// **主通道**（`POST /rest/api/v1/play`，服务端内容点播）的超时预算。
///
/// 为什么不能像历史那样固定 15s：
/// - 该端点虽只有几百字节载荷（客户端零上传），但**语义是同步的**——后端要
///   `resolveContentSongs` 查库解析出整队 + `playFrom` 落库 + 等设备
///   Stop→SetAVTransportURI→Play 完成（含 ~5s GENA 乐观窗口）才返回；
/// - 队列规模越大，后端解析/落库/投递的耗时越长。大歌单（数千首）实测会顶穿
///   15s → 客户端误判失败 → 回落 [playQueueOnPeer] 再推 2MB 整队，**等于把
///   一件事做两遍**，用户观感是「音箱先响一下又重来」或长时间无响应。
///
/// 公式与 [queueTransferBudget] 同源（10s 基线 + 30ms/首，封顶 180s），保证
/// 两条通道对「同一规模」的耐心一致，不会出现主通道先放弃、回落通道还在等的错位。
Duration contentPlayBudget(int itemCount) => queueTransferBudget(itemCount);

/// 控制器基类：持**全部共享字段**、`build()` 与 `ref.onDispose` 清理，
/// 以及门禁/守卫锚定必须留在本文件的实现（`_registerSelf` / `_waitForLocalPeerId` /
/// `fetchLocalQueueForRestore` / `pushLocalToPeer` / `_tick`）与其私有闭包、
/// 跨段编排收尾（`_resetPeer` / `_abandonLocalSession` / `_clearSourceQueue`）。
///
/// 为什么要有这一层：`mixin X on CastPeerController` 与 `class CastPeerController
/// with X` 是自引用继承（编译期 recursive_interface_inheritance），而 cast 域约 85 个
/// 测试 fake 都写 `extends CastPeerController`，具体类不能下沉。故照抄仓库先例
/// （lib/providers/player/player_provider.dart + player_seek.dart）：
/// 抽象基类 + `on` 基类的 mixin + 具体子类装配。
///
/// 门禁为什么钉在这里：tool/check-boot-latency.mjs 与 tool/handoff_chain_scan.dart
/// 都只读 `cast_peer_provider.dart` 单文件文本（前者要 `_registerSelf` 调用
/// `_waitForApiCredentialsReady`、`_waitForLocalPeerId` 调用 `_ensurePeerIdReady` +
/// `kPeerIdWaitBudget`、`fetchLocalQueueForRestore` 调用 `_waitForLocalPeerId`，
/// 后者要 `pushLocalToPeer` 体里主通道优先 + `Lucky WAF` 闸门说明），
/// 故这些实现与其传递依赖只能留在主文件。
abstract class CastPeerControllerBase extends Notifier<CastPeerState> {
  // ==================== 跨段接口（实现分散在 discovery / session / queue 三个 part）====================
  // 为什么声明在这里：Dart 里 mixin 的 `this` 只看得见它的 `on` 类型；
  // 而 Dart 的 `mixin X on CastPeerController` + `class CastPeerController with X`
  // 是自引用（recursive_interface_inheritance），编译不过。故本库采用仓库既有先例
  // （见 lib/providers/player/player_provider.dart + player_seek.dart）：
  // 抽象基类持共享字段与跨段契约，三个 mixin `on` 该基类，具体类只做装配。
  // 这些声明让「发现段调会话段 switchTo」「基类调队列段 playContentOnPeer」可见；
  // 实现仍在各自分段文件里，归属不被打散。
  void stopHeartbeat();
  Future<bool> switchTo(PeerInfo peer);
  Future<void> backToLocal({bool resumeLocal = false});
  Future<void> stopCasting();
  /// 作废本地队列「上次已同步」缓存（实现见队列段 `cast_peer_queue.dart`）。
  void resetLocalQueueSyncCache();

  /// 释放投屏后台保活（实现与会话段同址：`cast_peer_session.dart`）。
  ///
  /// 声明在基类是必需的：`ref.onDispose` 在基类里，而基类看不见 `on` 它的
  /// mixin 成员（Dart 只让 mixin 的 `this` 看见 `on` 类型）。
  void _releaseCastKeepAlive();
  void _watchLocalQueue();
  Future<bool> playContentOnPeer({
    required String type,
    required String id,
    String? songId,
    int? startIndex,
    List<Map<String, dynamic>>? localItems,
    int? localStartIndex,

    /// 流转场景:目标端应落的**起始位置**(秒)。服务端起播后自行 seek,回执里
    /// 用 `position` 回报实际落点。0 / null = 从头播(既有行为)。
    double? positionSeconds,

    /// 显式播放模式(如关键词漫游 `shuffle`):非空时透传给后端并覆写设备模式。
    String? playMode,
  });
  Future<bool> _pushQueueAndPlay(
    String peerId,
    List<Map<String, dynamic>> items,
    int startIndex, {

    /// 流转场景:目标端应落的起始位置(秒)。cast 目标由服务端起播后 seek;
    /// local 目标由服务端把起点塞进当次队列快照(startPosition),客户端自行落位。
    double? positionSeconds,

    /// 显式播放模式(如关键词漫游 `shuffle`):非空时覆盖设备当前模式。
    String? playMode,
  });

  // ADR-2 阶段 3b：StateNotifier → Notifier 迁移（cast 域迁移的一部分）。
  // 为什么改用继承来的 `ref` getter：`NotifierProvider(CastPeerController.new)`
  // 要求零参 create，原「单参 Ref 构造」的类型 `Function(Ref)` 不可赋给
  // `Function()`，保留老构造函数会直接编译不过。
  //
  // 「存活」语义用 `_mounted` + ref.onDispose 仿真（对齐 crossfade_provider.dart 的
  // ADR-23 阶段 3 先例）。为什么不沿用 StateNotifier 的已挂载 getter/可覆写 dispose：
  // 2.6 的 Notifier 两者都不透出；且 invalidate 会 **复用同一实例重跑 build()**
  // （StateNotifier 是新建实例），原来挂在 dispose 里的 Timer/心跳清理若不改挂到
  // ref.onDispose，重跑 build() 就会残留旧 Timer，造成重复轮询与资源泄漏。故这里把
  // 清理逐 run 绑定到 onDispose，与旧 dispose 的释放时机等价。
  bool _mounted = true;

  @override
  CastPeerState build() {
    _mounted = true;
    ref.onDispose(() {
      _mounted = false;
      _stopTimers();
      // 进程内的原生保活（唤醒锁 / Wi-Fi 高性能锁）不能跟着 notifier 泄漏。
      _releaseCastKeepAlive();
      _peersTimer?.cancel();
      _peersTimer = null;
      stopHeartbeat();
    });
    return const CastPeerState();
  }

  Timer? _pollTimer;

  Timer? _tickTimer;

  Timer? _heartbeatTimer;

  Timer? _peersTimer;

  /// peers 周期刷新的可见性监听是否已挂（一次即可，随 notifier 生命周期销毁）。
  bool _peersVisibilityListenerAttached = false;

  /// 启动自动选中(#5)只评估一次:首次拉到非空播放端列表后置位,
  /// 避免会话中途擅自改控制目标。
  bool _autoTargetDone = false;

  String? _localPeerId;

  /// 最近一次「鉴权被拒」(401)的时刻。冷却窗口内停止补注册与心跳,
  /// 避免每 30s 把服务端日志刷满「认证失败」(见 [kAuthRejectedCooldown])。
  DateTime? _authRejectedAt;

  /// 本机 peer 的对外 ID(`local:<uid>`,打码视图;真实实例 ID 只在服务端)。
  /// 播放器据此拉取服务端权威洗牌序列(SEE SPEC:洗牌序列唯一权威在服务端)。
  String? get localPeerId => _localPeerId;

  /// 注册完成信号:[_registerSelf] 拿到 peerId 落地时 complete(值为 peerId)。
  /// [fetchLocalQueueForRestore] 用它替换历史上的 100ms 空转轮询 —— 注册一落地
  /// 等待方立即被唤醒,不再逐 100ms 醒来查表。Completer 由等待方按需创建
  /// ([_ensurePeerIdReady]),已完成则重建,天然兼容 hot restart / 重注册周期。
  Completer<String>? _localPeerIdReady;

  /// 取「下一次注册完成」信号;不存在或已消费过则新建一个。
  Completer<String> _ensurePeerIdReady() {
    var completer = _localPeerIdReady;
    if (completer == null || completer.isCompleted) {
      completer = Completer<String>();
      _localPeerIdReady = completer;
    }
    return completer;
  }

  /// 连续轮询失败计数(离线判定)。
  int _failureCount = 0;

  /// 上次轮询读到的 position(用于「position 真实前进」播放态自愈判定)。
  double _lastPollPosition = -1;

  /// 最近一次本端发起 seek 的时刻(ms)。用于丢弃「seek 之前采样」的上报 ——
  /// 远端客户端要等下一个上报周期(~4s)才回新位置,期间轮询读到的仍是旧采样,
  /// 采纳它会把刚拖好的进度条拽回 seek 之前(与 HA 卡片 `_seekIssuedAt` 同款)。
  int _seekIssuedAtMs = 0;

  /// seek REST 响应返回时刻(ms)。服务端 seek 同步语义:响应返回 = 位置锚点已落位,
  /// 故「在此之前发起」的状态拉取数据可能早于 seek → 丢弃(MA 因果判定,无固定窗口)。
  int _seekAckAtMs = 0;

  /// 最近一次 seek 的目标位置(秒):重投间隙设备报 TRANSITIONING-0 是"还没开始播",
  /// 不是"回到开头" —— ack 后窗口内这类 0 采样一律屏蔽,保持乐观值(见 pollOnce)。
  /// 落位(采纳到目标附近)/换歌/超时即清除。
  double? _seekTargetSeconds;

  /// 最近一次状态轮询的发起时刻(ms):与 [_seekAckAtMs] 比较判因果。
  int _pollStartedAtMs = 0;

  /// 乱序令牌(对齐 HA 卡片 vSeq):每次 [_tick] 启动自增,响应落地时序号不匹配
  /// 即说明已有更新一轮 tick 启动 → 本轮结果作废。命令点频繁 `unawaited(pollOnce)`
  /// 与 2s 周期轮询并发,无令牌时旧响应后到会把新状态(position/曲目/播放态)
  /// 整个覆盖回去,表现为「操作后 UI 短暂跳回旧值再恢复」。
  int _tickSeq = 0;

  /// 最近一次本端下发**音量类命令**(volume / mute)的时刻(ms)。
  /// 与 seek 同因:远端客户端的音量也是周期上报的,连续拖动时(20→50→30)
  /// 上报回来的可能还是上一拍的 50,会把手上的 30 顶掉。
  int _volumeCommandAtMs = 0;

  /// 最近一次本端下发**静音命令**的时刻(ms)。
  /// 与 [_volumeCommandAtMs] 分开:静音要等设备 ACK 才在 /status 翻转,而组静音
  /// 目标的 `updatedAt` 是服务端处理时刻(恒 ≈ now),采样判据失效 ⇒ 需要按
  /// 「回读是否与目标一致」做确认窗口(见 [applyMutedEchoGuard])。
  int _muteCommandAtMs = 0;

  /// 最近一次本端下发**传输类命令**(play / pause)的时刻(ms)。
  /// 远端上报滞后会让刚点的暂停被顶回「播放中」(详见 _applyTransportShadow)。
  int _transportCommandAtMs = 0;

  /// 队列自然播完检测:设备上一轮是否处于活跃播放。
  bool _wasActivePlaying = false;

  /// 自设备开始播放以来,客户端是否发过传输命令(stop/pause/切歌/加歌等)。
  /// 若设备从活跃播放跳变为非活跃且期间无用户命令,即判定为「队列自然播完」。
  bool _userCommandSincePlaying = false;

  /// 离开本机时的本地播放状态快照(回本机时恢复,保证「切换前设备」逻辑不丢)。
  LocalPlaybackSnapshot? _localSnapshot;

  /// 本控制器是否持有投屏后台保活（唤醒锁 + Wi-Fi 高性能锁）。
  ///
  /// 只做「成对」校验：重复 acquire 不再加引用，未持有时的 release 直接忽略 ——
  /// 否则会把 DLNA 直投那条链路（共用同一个引用计数器）的引用数减穿。
  bool _castKeepAliveHeld = false;

  /// 自适应轮询间隔(2s 基准,失败翻倍上限 8s;判定离线后改固定快重试,
  /// 见 [kPeerOfflinePollInterval])。
  Duration _pollInterval = const Duration(seconds: 2);

  /// 平滑进度插值间隔:桌面 500ms(降低 Windows 高频重建),手机 250ms。
  int get _progressTickMs =>
      resolveProgressTickMs(isWeb: kIsWeb, platform: defaultTargetPlatform);

  /// 注册本端(不碰心跳/监听),供 registerAndHeartbeat 与心跳补注册复用。
  ///
  /// [attempt] 为就近重试计数：冷启动时注册是由 auth 状态翻转**立刻**触发的，
  /// 而那一刻 API client 的 token 可能还没注入 → 必然 401。演进：等 30s 心跳补注册
  /// → 固定 900ms 盲等后重试一次 → **事件驱动**等「API client 凭证就绪」信号
  /// (见 apiCredentialsReadyProvider)。如今再把它**前置到首发之前**：首发直接等
  /// 信号，正常冷启动连那一次 401 都不再产生（Opt-2）；信号在预算内未到才退化为
  /// 「首发 + 一次重试」的兜底。401 也走这一条重试（Fix-2 契约）；重试**仍**被拒
  /// 才判定为真 401 进入冷却抑制，见 [_noteAuthRejected]。
  Future<void> _registerSelf({int attempt = 0}) async {
    // Opt-2:首发前先等「凭证就绪」信号。
    // 注册由 auth 状态翻转**立刻**触发,而那一刻 subsonicApiClient 的 token 往往
    // 还没随活跃库重建注入(setLibrary)→ 首发必然 401,也就是服务端日志里那条
    // 「认证失败」。等信号到再发,正常冷启动不再产生 401;凭证早已就绪则零等待。
    // 放在首次尝试**之前**而不是失败之后重试:重试只能事后补救,请求已经白打一次。
    if (attempt == 0) {
      await _waitForApiCredentialsReady();
      if (!_mounted) return;
    }
    final client = ref.read(subsonicApiClientProvider);
    try {
      // Android 默认用系统设备名作为客户端名称（取不到则回退空名，由服务端用账号名兜底）。
      // 后端仍可对该实例改名；改名只在展示层覆盖，不会改掉这里上报的设备名。
      final deviceName = await AndroidPlatformInfo.deviceName();
      final deviceCard = <String, String>{..._deviceCard()};
      if (deviceName != null) deviceCard['model'] = deviceName;
      final resp = await client.postRaw(
        '/rest/api/v1/peers/register',
        data: <String, dynamic>{
          'name': deviceName ?? '',
          // 设备名片:服务端据此把本实例分进侧边栏「播放器」页的「客户端」模块、
          // 并在切换器里显示机型名/电脑名(而不是笼统的「本机」或账号名)。
          ...deviceCard,
        },
      );
      if (resp is Map<String, dynamic> &&
          resp['peer'] is Map<String, dynamic>) {
        final peer = resp['peer'] as Map<String, dynamic>;
        final pid = peer['peerId'];
        if (pid is String && pid.isNotEmpty) {
          _localPeerId = pid;
          BootTrace.markOnce('peer_registered');
          // 唤醒等待注册落地的恢复流程(见 fetchLocalQueueForRestore):
          // 已有等待方在等就 complete;没人等则保持静默,等待方以后到来时
          // 会走「_localPeerId 已就绪」的同步快路径,不会漏掉本次结果。
          final ready = _localPeerIdReady;
          if (ready != null && !ready.isCompleted) {
            ready.complete(pid);
          }
          // 同一个 peerId 也是 WS 广播里 peer_id 的形式(maskLocalPeerId 的输出),
          // 本端据此识别「这条队列变更广播是发给我的」,见 peer_remote_control_provider。
          ref.read(peerRemoteControlProvider.notifier).noteSelfPeerId(pid);
        }
      }
      // 注册成功:清掉可能残留的「鉴权被拒」抑制。
      _authRejectedAt = null;
    } catch (e) {
      // 401 也先走一次「凭证就绪即重试」(Fix-2 契约):首发前的等待有 2s 预算上限,
      // 凭证迟到(慢盘读库等)时首发仍会 401,等信号一到重试即可落地;凭证早已
      // 就绪则零等待当场重试。重试**仍**被 401 拒 ⇒ token 真的过期 / 服务端
      // JWT 密钥已轮换 ⇒ 进入冷却抑制(见 _noteAuthRejected),避免 30s 心跳
      // 每拍刷服务端「认证失败」日志。
      if (attempt < 1) {
        await _waitForApiCredentialsReady();
        if (_mounted) return _registerSelf(attempt: attempt + 1);
        return;
      }
      if (_statusCodeOf(e) == 401) _noteAuthRejected();
      // 注册失败不阻塞登录;冷却窗口过期后由 30s 心跳周期补注册(见 startHeartbeat)。
      Logger.debugWithTag('CAST-PEER', 'register self peer failed: $e');
    }
  }

  /// 等待 API client 凭证就绪(带预算上限),替代历史固定 900ms 盲等重试。
  ///
  /// - 凭证已就绪(活跃库已注入 client)→ 立即返回,零等待;
  /// - 未就绪 → 挂在 [apiCredentialsReadyProvider] 上,活跃库一发射即唤醒;
  /// - 预算内仍未就绪(无库 / 极端时序)→ 到点放行,保留仅此一次的重试,
  ///   不会死等;
  /// - 测试环境客户端被整体 override、凭证链不装配 → 直接零等待重试。
  Future<void> _waitForApiCredentialsReady() async {
    // `flutter test` 下凭证链不装配,等待会空转到预算上限 → 默认直接放行。
    // 用例可用 [debugAwaitCredentials] 打开真实等待路径,验证 Opt-2 的等待语义。
    if (!CastPeerController.debugAwaitCredentials &&
        Platform.environment['FLUTTER_TEST'] != null) {
      return;
    }
    const budget = Duration(seconds: 2);
    try {
      await ref
          .read(apiCredentialsReadyProvider)
          .timeout(budget, onTimeout: () {});
    } catch (e) {
      // 信号源在当前环境不可用(链路异常):不阻塞重试路径。
      Logger.debugWithTag('CAST-PEER', 'wait for api credentials failed: $e');
    }
  }

  /// 取失败响应的 HTTP 状态码;非 Dio 失败响应(超时/连接错误等)返回 null。
  /// 用来把「真 401(鉴权被拒)」与「网络失败」分开:两者都该重试是错的 ——
  /// 401 重试注定同样被拒,只会把服务端日志刷满。
  static int? _statusCodeOf(Object e) =>
      e is DioException ? e.response?.statusCode : null;

  /// 记录一次「鉴权被拒」:冷却窗口内抑制补注册/心跳,且只打一条 warn。
  void _noteAuthRejected() {
    final now = DateTime.now();
    final last = _authRejectedAt;
    _authRejectedAt = now;
    if (last != null && now.difference(last) < kAuthRejectedCooldown) return;
    Logger.warnWithTag(
      'CAST-PEER',
      'peer register unauthorized(401): token expired or server secret '
          'rotated;pausing register/heartbeat for '
          '${kAuthRejectedCooldown.inMinutes}min, recovers after re-login',
    );
  }

  /// 「鉴权被拒」抑制是否仍然有效(冷却窗口内);窗口过期即自动解除。
  bool get _authRejectedActive {
    final at = _authRejectedAt;
    if (at == null) return false;
    if (DateTime.now().difference(at) < kAuthRejectedCooldown) return true;
    _authRejectedAt = null;
    return false;
  }

  /// 本端设备名片:platform(平台)+ model(设备名)。
  /// 桌面端取 `Platform.localHostname`(Windows 计算机名);Android 的系统设备名由
  /// [_registerSelf] 读取后同时写入默认名称与这里的 model。
  Map<String, String> _deviceCard() {
    try {
      final platform = Platform.isWindows
          ? 'windows'
          : Platform.isAndroid
          ? 'android'
          : Platform.isIOS
          ? 'ios'
          : Platform.isMacOS
          ? 'macos'
          : Platform.isLinux
          ? 'linux'
          : '';
      final isMobile = Platform.isAndroid || Platform.isIOS;
      final host = isMobile ? '' : Platform.localHostname;
      return <String, String>{
        if (platform.isNotEmpty) 'platform': platform,
        if (host.isNotEmpty) 'model': host,
      };
    } catch (e) {
      Logger.debugWithTag('CAST-PEER', 'device card unavailable: $e');
      return const <String, String>{};
    }
  }

  // ==================== 本机播放状态上报(供别的播放端遥控时镜像)====================
  //
  // 本机播放的传输状态(是否在播 / 播到第几秒 / 音量)权威在本地 just_audio,服务端
  // 只存队列元数据,光靠队列快照答不出传输状态。当**别的**播放端(网页 / HA / 另
  // 一台客户端)切成遥控本端时,它靠轮询 `GET /peers/:id/status` 镜像进度条与播放
  // 按钮 —— 没有这份上报,对端只能读到队列快照,进度条恒为 0、按钮恒显示「未播放」,
  // 遥控就变成了盲操。
  //
  // 上报节奏:播放/暂停/切歌**事件**立即上报(对端下个 2s 轮询周期就能看到变化),
  // 播放中再按 4s 周期补报刷新进度;服务端侧 TTL 30s(见 PeerManager.getLocalStatusReport)。
  // 投屏中(本端只是遥控器、本地不出声)如实上报 STOPPED。
  Timer? _statusTimer;

  bool _statusWatcherOn = false;

  // ==================== 本机队列上报(服务端隔离账本) ====================
  //
  // 本机播放(just_audio)的队列权威在客户端;这里把它镜像到服务端账号名下
  // **本播放端**那一行(对外 peerId 恒为 local:<userId>,服务端按请求头里的临时端
  // ID 落到本安装)。三个收益:
  //   1. 服务端预探测能替本机链路向前扫描坏源(与投屏链路共用同一颗大脑);
  //   2. 同账号多个播放端(多个标签页 / 网页 + 桌面客户端)互不覆盖 —— 历史实现
  //      里它们共用 local:<userId> 一个坑位,谁后连谁把队列顶掉;
  //   3. 队列不会被误清:服务端改成「6 小时未变动 且 该端离线 6 小时」才回收。
  //
  // 投屏中不上报 —— 此时本机只是遥控器,界面镜像的队列归设备,写成本机队列是错的。
  Timer? _localQueueTimer;

  bool _localQueueWatcherOn = false;

  /// 最近一次已上报的队列长度:用于「空队列不主动擦掉服务端」的判定
  /// (App 启动/切歌空窗期本机队列可能瞬时为空,不应把服务端队列清掉)。
  int _lastPushedLocalCount = 0;

  String? _lastPushedLocalMode;

  /// 恢复快照请求的连接闸等待（b54a）。
  ///
  /// 背景：快照请求跑在启动恢复路径上，冷启动时多半还没连通，请求发出去
  /// 必然失败回退本地 —— 而首页区块都过 [ConnectionGate.wait] 等连通才拉，
  /// 播放控制反而最后上屏。这里让快照请求也过闸：等待本次会话**首次真实
  /// 连通**（[AddressPool.sessionEverConnected]，唯一写入点是探测成功的
  /// 分支；刻意**不**用 `sessionConnectedProvider`/`status == ok` 反推 ——
  /// 持久化恢复的地址自带上次的 `ok`，那是 stale 的），语义与
  /// [kConnectionGateBudget] 对齐：等到放行、[restoreSnapshotGateBudget]
  /// 到期也放行 —— 闸是加速器，不是门禁。
  ///
  /// 等待信号用 [AddressPool.addOnSessionEverConnected] 回调而不是监听
  /// `sessionEverConnectedProvider`：后者是快照 Provider，`_everProbedOk`
  /// 翻真时不会重建/通知，监听它永远收不到事件。地址池为空（首装未配置
  /// 服务器）没有可等的连接，直接放行；没有探测在飞时顺手踢一轮
  /// `probeAll`（复用其 in-flight 去重，不会变成探测风暴）。
  Future<void> _waitForRestoreConnectionGate() async {
    final AddressPool? pool = _tryReadAddressPool();
    if (pool == null || pool.addresses.isEmpty) return;
    if (pool.sessionEverConnected) return;
    if (!pool.isProbing) {
      unawaited(() async {
        try {
          await pool.probeAll();
        } catch (e) {
          Logger.debugWithTag(
            'CAST-PEER',
            'restore gate probe settle error: $e',
          );
        }
      }());
    }
    final waiter = Completer<void>();
    void onFirstConnect() {
      if (!waiter.isCompleted) waiter.complete();
    }

    pool.addOnSessionEverConnected(onFirstConnect);
    try {
      await waiter.future.timeout(restoreSnapshotGateBudget);
      Logger.debugWithTag('CAST-PEER', 'restore snapshot gate released');
    } on TimeoutException {
      // 预算到期 → 照常尽力发出。绝不抛错、绝不阻塞启动恢复。
      Logger.debugWithTag(
        'CAST-PEER',
        'restore snapshot gate budget exhausted, proceed best-effort',
      );
    } finally {
      pool.removeOnSessionEverConnected(onFirstConnect);
    }
  }

  /// 测试注入点：连接闸等待（fetchLocalQueueForRestore 在 FLUTTER_TEST 下
  /// 入口短路，闸的分支覆盖走这里；见 b39b2 waitForLocalPeerIdForTest 先例）。
  @visibleForTesting
  Future<void> waitForRestoreConnectionGateForTest() =>
      _waitForRestoreConnectionGate();

  AddressPool? _tryReadAddressPool() {
    try {
      return ref.read(addressPoolProvider);
    } catch (e) {
      Logger.debugWithTag('CAST-PEER', 'address pool unavailable: $e');
      return null;
    }
  }

  /// 拉取服务端的本机队列快照(启动恢复「新鲜度竞速」用,见
  /// _restorePlaybackSession)。
  ///
  /// b54a:服务端请求前先过连接闸([_waitForRestoreConnectionGate]),等本次
  /// 会话首次真实连通再发 —— 冷启动抢跑只会白打一次必败请求,然后回退本地,
  /// 而连接建立后没有任何人重跑恢复。
  ///
  /// 返回原始快照(items/currentIndex/playMode/updatedAt),失败或空队列
  /// 返回 null,绝不抛出 —— 恢复流程不能被它卡死。未注册时**事件驱动**等待
  /// 注册完成(本方法跑在启动恢复路径上,注册通常同时在跑;注册一落地
  /// Completer 即刻唤醒本等待,不再逐 100ms 空转轮询),最多等
  /// [kPeerIdWaitBudget],超时即放弃快照回退本地会话;测试环境直接
  /// 短路(避免 timeout 的 Timer 撞 flutter_test 不变量)。
  Future<Map<String, dynamic>?> fetchLocalQueueForRestore() async {
    if (state.activePeer != null) return null; // 投屏中:队列归设备
    if (Platform.environment['FLUTTER_TEST'] != null) return null;
    final pid = await _waitForLocalPeerId();
    if (pid == null || pid.isEmpty) return null;
    // 连接闸(b54a):等本次会话首次真实连通再发,别让快照请求抢跑在连接
    // 建立之前(与首页区块的 ConnectionGate.wait 同一动机)。
    await _waitForRestoreConnectionGate();
    if (!_mounted) return null;
    // 恢复窗口预算必须短:快照拉不到就回退本地会话,不能拖住启动。
    const budget = Duration(seconds: 5);
    try {
      final client = ref.read(subsonicApiClientProvider);
      final data =
          await client
                  .getRaw(
                    '/rest/api/v1/peers/${Uri.encodeComponent(pid)}/queue',
                    receiveTimeout: budget,
                  )
                  .timeout(budget)
              as Map<String, dynamic>;
      final items = data['items'];
      if (items is! List || items.isEmpty) return null;
      return data;
    } catch (e) {
      Logger.debugWithTag('CAST-PEER', 'restore snapshot fetch failed: $e');
      return null;
    }
  }

  /// 事件驱动等待本端 peerId 落地(见 [fetchLocalQueueForRestore])。
  ///
  /// - 已注册 → 同步快路径直接返回,零等待;
  /// - 未注册 → 挂在注册完成信号上,[_registerSelf] 一落地即刻唤醒;
  /// - 超过 [kPeerIdWaitBudget] 注册仍未完成(服务端不可达 / 未登录)→
  ///   放弃等待返回当前值(可能为 null),调用方回退本地会话恢复。
  Future<String?> _waitForLocalPeerId() async {
    final pid = _localPeerId;
    if (pid != null && pid.isNotEmpty) return pid;
    try {
      final ready = await _ensurePeerIdReady().future.timeout(
        CastPeerController.kPeerIdWaitBudget,
      );
      if (ready.isNotEmpty) return ready;
    } on TimeoutException {
      // 预算内注册未落地:恢复流程不等了,回退本地会话。
    } catch (e) {
      // 等待被打断(极小概率的 completer 异常):按当前值兜底,不阻塞启动。
      Logger.debugWithTag('CAST-PEER', 'wait for local peer id failed: $e');
    }
    return _localPeerId;
  }

  /// 推到音箱：把**本机**的播放队列 + 当前进度推给 [peer]，从同一进度接续播放，
  /// 本机暂停（接续搬移语义：搬完原边停止）。
  ///
  /// 仅在本机真正在放（无 activePeer）时可用——投屏态下本机队列只是远端镜像，
  /// 没有「本机播放现场」可搬。链路：switchTo(快照+暂停本机) → **主通道优先**。
  ///
  /// **主通道优先（2026-09-10 修复）**：本机队列若源自服务端可解析的内容
  /// （歌单/专辑/艺术家，见 [queueOriginProvider]），则只传
  /// `{type, id, songId=当前曲}` 让服务端自行查库解析队列 —— 几百字节，
  /// 且享有服务端多源优选与换源回退。
  ///
  /// 为什么搬移路径也必须走主通道（历史缺口，实测数据）：
  /// 搬移此前**只**做整队推送，payload 随队列规模线性膨胀——3251 首实测
  /// **642.3KB / 8411ms**（公网），而主通道仅 **115B / 205ms**，即缩约
  /// **5720×**、快约 **27×**。
  ///
  /// **更关键：公网入口（Lucky WAF）对大批量 POST body 有硬闸门**——
  /// 超过约 90KB（≈300 首）即被反代以 403 拒绝（`<title>403 - Lucky WAF</title>`，
  /// 不是服务端拒绝）。即整队推送在公网**不是慢，而是根本发不出去**，
  /// 大歌单搬移必然失败。主通道 body 恒为几百字节，天然不受闸门限制，因此
  /// **主通道优先是可用性要求，不是性能优化**。
  ///
  /// ⚠️ 复测注意：若闸门被临时关闭（维护期间），`tool/verify_handoff_main_channel.py`
  /// 会看到 541KB/642KB 也返回 200 —— 那是**闸门关闭态**，不能据此认为
  /// 整队推送可用，更不能据此回退主通道优先。判定闸门是否生效：看响应体是否
  /// 出现 `Lucky WAF` 或 403，而不是只看体积。
  ///
  /// 来源不可解析时（首页随机 discover / 搜索结果 search / 本地任意队列 other、
  /// 或来源 id 缺失）仍回落整队推送 —— 服务端无从重建这些队列，只能原样搬运。
  /// 队列流转:把 [from] 的队列整体交给 [to] 播放 —— 快捷区拖拽的落地动作。
  ///
  /// 设计目标:**音乐可以随时在不同播放端之间流转**(任意两端,不限于本机)。
  /// 三条路由,前两条复用既有能力,只有「远端 → 远端」走新端点:
  ///   1. 本机 → 远端:[pushLocalToPeer](主通道 /v1/play,本机队列来源可解析);
  ///   2. 远端 → 本机:[pullPeerToLocal](搬回本机 just_audio 播);
  ///   3. 远端 → 远端:`POST /peers/:to/queue/transfer-from { from }` ——
  ///      服务端内部从源端取队列再写给目标端,**不收 items**(队列实体本就在服务端),
  ///      所以几千首的队列也是一次请求,不存在大队列 body 的体积闸门问题。
  ///
  /// 语义为**搬移**:源端在成功后停止(与 pullPeerToLocal 的「搬完原边停止」一致)。
  /// 本机做源端的收尾(流转推送/销毁共用)：**内存会话一并抛弃**。
  /// clearQueue(keepCurrent: false) 会停掉音频会话并清空内存队列；
  /// 服务端权威队列由 [_clearSourceQueue] 负责。两者配套 = 「本机的播放
  /// 上下文彻底清掉」，与远端源端的 stop+clear 同一口径。
  /// 「回本机续播」快照同属本机上下文，一并作废（见方法内注释）。
  Future<void> _abandonLocalSession() async {
    // 离开本机时冻结的「回本机续播」快照一并作废：它记录的是**这个**本机会话，
    // 而本机会话刚被销毁/搬走。留着它，之后点「本机」时 _restoreLocalSnapshot
    // 会把刚丢掉的队列与那首歌原样搬回来并续播（它不看来源死活），
    // 等于销毁根本没生效。
    _localSnapshot = null;
    // 本机作为源端被搬走:服务端本机队列已清空(见 _resetPeer),本地「上次已同步」
    // 缓存必须一并作废 —— 否则之后从投流接回本机时,同歌曲序列会被 sameAsSynced
    // 短路而跳过整队重推,服务端空队列回声把本机播放清掉。
    resetLocalQueueSyncCache();
    try {
      await ref.read(playerProvider.notifier).clearQueue(keepCurrent: false);
    } catch (e) {
      Logger.debugWithTag('CAST-PEER', 'abandonLocalSession failed: $e');
    }
  }

  /// 搬移语义收尾：清空源端的服务端权威队列（流转 = 搬走，不是复制）。
  ///
  /// best-effort：清空失败不影响流转结果（队列已搬到目标端并起播）。
  /// 本机做**源端**时配合 [_abandonLocalSession] 把内存会话也一并抛弃。
  ///
  /// 现仅供 [_resetPeer] 作**旧服务端降级**用；正常路径一律走 [_resetPeer]。
  Future<void> _clearSourceQueue(String peerId) async {
    if (peerId.isEmpty) {
      // 不再静默返回：本机做源端时若拿不到 localPeerId，服务端队列一次都不会清，
      // 而调用方看起来「已经清过了」——这种静默失败最难查，必须留痕。
      Logger.debugWithTag(
        'CAST-PEER',
        'clearSourceQueue skipped: empty peerId (local peer not registered?)',
      );
      return;
    }
    final client = ref.read(subsonicApiClientProvider);
    try {
      await client
          .deleteRaw('/rest/api/v1/peers/${Uri.encodeComponent(peerId)}/queue')
          .timeout(const Duration(seconds: 8));
    } catch (e) {
      Logger.debugWithTag('CAST-PEER', 'clearSourceQueue($peerId) failed: $e');
    }
  }

  /// 彻底重置一个播放端的播放状态（流转「搬走」/ 回收站「销毁」的源端收尾）：
  /// **停止 + 清空队列 + 清服务端运行态**（设备端媒体缓存、洗牌序列、定时暂停、
  /// 预探测，以及本机 /local-status 上报里的 state / position / volume / songId）。
  ///
  /// 取代原先零散的 `stop` + `DELETE /queue` 两步 —— 那两步只清队列实体，
  /// 运行态各留各的，于是源端队列虽空、GET /status 仍把它报成「在播某一首」。
  ///
  /// **刻意保留**：peer 注册（列表里还在，不会消失）与 playMode（用户设定，
  /// 不该被一次搬移或销毁带走）。
  ///
  /// 旧服务端没有该端点时自动降级回两步，保证不比现状更差。
  /// 返回值：stop 环节是否成功（清空队列永远 best-effort，不计入成败）。
  Future<bool> _resetPeer(String peerId) async {
    if (peerId.isEmpty) {
      Logger.debugWithTag(
        'CAST-PEER',
        'resetPeer skipped: empty peerId (local peer not registered?)',
      );
      return false;
    }
    // 用户主动触发的状态变更:先标记,免得轮询器把刚清掉的状态又盖回来。
    _markUserCommand();
    final client = ref.read(subsonicApiClientProvider);
    final base = '/rest/api/v1/peers/${Uri.encodeComponent(peerId)}';
    try {
      final res = await client
          .postRaw('$base/reset')
          .timeout(const Duration(seconds: 8));
      if (res is Map && res['success'] == true) return true;
    } catch (e) {
      Logger.debugWithTag(
        'CAST-PEER',
        'resetPeer($peerId) failed, fallback to stop+clear: $e',
      );
    }
    // 降级：旧服务端无 /reset —— 退回 stop + DELETE /queue。
    var stopped = true;
    try {
      await client.postRaw('$base/stop').timeout(const Duration(seconds: 8));
    } catch (e) {
      stopped = false;
      Logger.debugWithTag('CAST-PEER', 'resetPeer fallback stop failed: $e');
    }
    await _clearSourceQueue(peerId);
    return stopped;
  }

  Future<bool> pushLocalToPeer(PeerInfo peer) async {
    // 只排除「本端自己那条」(推给自己没有意义,与 switchTo 同一判据)。
    //
    // 这里原先是 `if (peer.isLocal) return false;` —— 一刀切把**另一台客户端**
    // 也挡在门外,于是「流转播放」里给别的客户端按推流箭头必然失败
    // (用户 2026-09-15 反馈:推到别的客户端不能用,接回本机反而正常)。
    // 该守卫来自「本机端还不可被遥控」的年代;现在服务端对 local 目标的
    // `/v1/play` 与 `/queue/play` 都已实现(写入目标实例的权威队列 → 目标客户端
    // 按 peer_queue_changed 跟随起播),与 DLNA 走的是**同一条链路**,故不应再特判。
    if (peer.isLocal && peer.self) return false;
    final ps = ref.read(playerProvider);
    if (ps.queue.isEmpty) return false;
    final items = ps.queue.map(songToQueueItem).toList(growable: false);
    final start = ps.currentIndex.clamp(0, items.length - 1);
    // 本机进度在 switchTo **之前**取:switchTo 会把本机暂停(接续搬移语义),
    // 之后读到的进度就冻住了 —— 越早取越贴近「用户按下流转那一刻」的位置。
    final localPosSeconds = ps.position.inMilliseconds / 1000.0;
    // 播放模式随队列一起流转(否则目标端沿用旧模式:本机顺序→目标随机会随机挑首,
    // 本机随机→目标顺序会丢掉随机)。
    final localMode = mapLocalPlayMode(ps.playbackMode);
    // 本机队列的来源（播放该队列时写入；discover/search/other 的
    // serverContentType 为 null）。必须在 switchTo 之前读——切换只动控制目标，
    // 但提前取值语义更清晰，也不受后续状态变化影响。
    final origin = ref.read(queueOriginProvider);
    final contentType = origin?.serverContentType;
    final contentId = origin?.id;
    final startSongId = start < items.length
        ? items[start]['songId'] as String?
        : null;
    if (state.activePeer?.peerId != peer.peerId) {
      final switched = await switchTo(peer);
      if (!switched) return false;
    }
    // 主通道：服务端按 {type,id} 自行解析队列，按 songId 身份定位起点（与排序无关）。
    // 失败（内容已删 / 服务端旧版无该端点 / 来源与库内不一致）→ 回落整队推送。
    if (contentType != null && contentId != null && contentId.isNotEmpty) {
      final ok = await playContentOnPeer(
        type: contentType,
        id: contentId,
        songId: startSongId,
        localItems: items,
        localStartIndex: start,
        positionSeconds: localPosSeconds,
        playMode: localMode,
      );
      if (ok) {
        await _resetPeer(_localPeerId ?? '');
        await _abandonLocalSession();
        return true;
      }
      Logger.debugWithTag(
        'CAST-PEER',
        'pushLocalToPeer: main channel failed for '
            '${origin?.kind.name}:$contentId, fallback to full-queue push',
      );
    }
    // 兜底：整队推送（来源服务端无从解析时必须走这条）。
    final pushed = await _pushQueueAndPlay(
      peer.peerId,
      items,
      start,
      positionSeconds: localPosSeconds,
      playMode: localMode,
    );
    if (pushed) {
      await _resetPeer(_localPeerId ?? '');
      await _abandonLocalSession();
    }
    return pushed;
  }

  void _stopTimers() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _tickTimer?.cancel();
    _tickTimer = null;
    _failureCount = 0;
    _lastPollPosition = -1;
    _seekIssuedAtMs = 0;
    _seekAckAtMs = 0;
    _pollStartedAtMs = 0;
  }

  /// 立即刷新一次。
  ///
  /// [fullQueue] = true 时强制拉**全量**队列快照；默认走轻量轮询
  /// （`?offset=start&size=1`，~0.6KB，详见 `_tick` 注释）。
  /// 本地命令改了队列结构（整队替换 / 增删 / 重排 / 跳播）后必须传 true，
  /// 否则镜像只认「服务端 total」——外部改队列且 total 不变时轻量路径抓不到。
  Future<void> pollOnce({bool fullQueue = false}) async {
    final peerId = state.activePeer?.peerId;
    if (peerId != null) await _tick(peerId, fullQueue: fullQueue);
  }

  /// 把远端**客户端实例**上报的 position 采样外推到「此刻」。
  ///
  /// 客户端实例的 position 是**周期性上报**的采样(实测约 4s 一次),不是实时值;
  /// 采样时刻由 `/status` 的 `reportedAt`(服务端时钟,ms)给出。
  ///
  /// 直接把采样值当「此刻」写进平滑进度,会把本地已在推进的时钟(250/500ms tick)
  /// 每轮询**拽回**旧值 —— 表现为进度条 / 歌词「前进一段又回退」(回退幅度 = 一个
  /// 上报周期,约 2~4s,不是固定 2s;本端 2s 轮询、远端 ~4s 上报,故每两轮一次)。
  /// 与 HA 卡片 v2.4.1 修的是同一个 bug(`_projectStatusPosition`)。
  ///
  /// 修法:`采样值 + (现在 − reportedAt)` 外推到此刻 —— 两次上报之间连续推进,
  /// 新上报只重新对齐锚点,不再回退。暂停时保持上报值(不外推,避免暂停态漂移)。
  ///
  /// 边界:**只有客户端实例的 status 带 reportedAt** —— DLNA / AirPlay / Sendspin /
  /// 群组的 status 走各自实时查询,没有该字段 → 原样返回,设备型链路行为完全不变。
  double _projectPolledPosition(PeerStatus s) => projectPolledPosition(
    status: s,
    nowMs: DateTime.now().millisecondsSinceEpoch,
  );

  /// 把「本端刚下发的**音量类**命令」叠加到滞后上报上。
  ///
  /// 远端客户端的音量与 position 一样是**周期上报**的(实测 ~4s 一次)。连续拖动
  /// (20 → 50 → 30)时,上报回来的可能还是上一拍的 50,直接采纳会把手上的 30
  /// **顶掉**,表现为「拖到 30 又跳回 50」。
  ///
  /// 判据:采样时刻(`reportedAt`)早于命令下发时刻 → 该采样不含本次命令结果,
  /// volume / muted 一律沿用本地值;采样时刻追上命令后自动恢复采纳。
  /// 无 `reportedAt`(设备型 peer 走实时查询)→ 原样返回,设备链路行为不变。
  /// 该上报是不是「命令下发**之前**采的样」—— 即尚未包含本次命令结果。
  ///
  /// 判据:采样时刻(`reportedAt`)早于命令下发时刻,且仍在保护窗口内。
  /// 无 `reportedAt`(设备型 peer 走实时查询)→ 恒 false,设备链路不受影响。
  bool _isStaleSample(PeerStatus s, int commandAtMs) => isStaleSample(
    status: s,
    commandAtMs: commandAtMs,
    nowMs: DateTime.now().millisecondsSinceEpoch,
  );

  PeerStatus _applyVolumeShadow(PeerStatus s) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final shadowed = applyVolumeShadow(
      incoming: s,
      current: state.status,
      commandAtMs: _volumeCommandAtMs,
      nowMs: nowMs,
    );
    // 静音再叠一层「回读确认」:音量影子靠采样时刻判陈旧,对**组/MA 目标**失效
    // (它们的采样时刻是服务端处理时刻,恒 ≈ now),必须按回读一致性兜住。
    return applyMutedEchoGuard(
      incoming: shadowed,
      current: state.status,
      muteCommandAtMs: _muteCommandAtMs,
      nowMs: nowMs,
    );
  }

  /// 播放/暂停(传输类)命令的影子,与音量同因。
  ///
  /// 点暂停后,陈旧上报仍是 `state=PLAYING` 且 position 还在前进 —— 不仅会覆盖
  /// 本地乐观置位,还会触发 `_tick` 里的 `advancing` 自愈(「position 在前进 → 判在播」)
  /// 把 PAUSED **强制改回 PLAYING**,表现为「点了暂停没反应 / 自己又播起来」。
  /// 故在窗口内:沿用在地状态,并停用 advancing 自愈(见 `_tick`)。
  PeerStatus _applyTransportShadow(PeerStatus s) => applyTransportShadow(
    incoming: s,
    current: state.status,
    commandAtMs: _transportCommandAtMs,
    nowMs: DateTime.now().millisecondsSinceEpoch,
  );

  Future<void> _tick(String peerId, {bool fullQueue = false}) async {
    final client = ref.read(subsonicApiClientProvider);
    if (!_mounted) return;
    // 轮询期间用户可能已切换/回本机:控制目标不再是该 peer 时,本次结果作废。
    // 若不加此守卫,回本机恢复本地快照后,仍在途的轮询响应会把后端队列/状态再次
    // 镜像到 playerProvider,导致 UI 显示后端播放态而本机实际在播另一首歌。
    if (state.activePeer?.peerId != peerId) return;
    final seq = ++_tickSeq; // 乱序令牌:只允许最新一轮 tick 回写(见 _tickSeq 注释)
    final base = '/rest/api/v1/peers/${Uri.encodeComponent(peerId)}';
    try {
      _pollStartedAtMs = DateTime.now().millisecondsSinceEpoch; // 因果判定基准(对齐卡片)
      final st = await client
          .getRaw('$base/status')
          .timeout(const Duration(seconds: 6));
      final next = PeerStatus.fromJson((st as Map).cast<String, dynamic>());
      // R1+R2 双保险:await 期间已有更新一轮 tick 启动(乱序),或用户已切换
      // peer/回本机 → 本轮响应作废,不回写(对齐卡片 await 后的丢弃判定)。
      if (!_mounted || seq != _tickSeq || state.activePeer?.peerId != peerId) {
        return;
      }

      // 播放状态自愈(对齐前端 startCastPoll):部分 DLNA 设备经「清空→重选→重新播放」
      // 后 GENA 事件缓存的 state 停留在旧值(如 STOPPED)并覆盖 SOAP 实时 PLAYING,
      // 轮询读到 state=STOPPED 却 position 仍在前进(进度条在走)。此时以「position 真实
      // 前进」作为在播的权威证据,强制 playing=true,避免按钮卡在「未播放」。
      // 传输类命令(play/pause)刚下发时,陈旧上报的 position 仍在前进,若照常做
      // 「position 前进 → 判在播」自愈,会把刚点的**暂停**改回 PLAYING
      // (表现为「点了暂停没反应,自己又播起来」)→ 窗口内先停用该自愈。
      final transportStale = _isStaleSample(next, _transportCommandAtMs);
      final advancing =
          !transportStale &&
          next.durationSeconds > 0 &&
          next.positionSeconds > _lastPollPosition &&
          next.positionSeconds < next.durationSeconds;
      _lastPollPosition = next.positionSeconds;
      final healedStatus = (advancing && next.state != 'PLAYING')
          ? next.copyWith(state: 'PLAYING', active: true)
          : next;
      // 沿用本端刚置位的播放/暂停态,不被滞后上报顶掉。
      final effectiveStatus = _applyTransportShadow(healedStatus);

      // 播放活跃记账(供下面的「整轮播完」判定用)。
      // 注意:**不再**用「设备从活跃变为非活跃」当播完判据 —— 桥/会话每次重建
      // (AirPlay warm-reuse-poisoned → FLUSH → 新 gen、DLNA 清空重选)都会掉一拍
      // inactive,旧实现会把它判成「整轮播完」并通知随机歌曲续播,续播又整队重推
      // → 桥再重建,形成 1~2 秒一跳的自激循环(2026-11-10 现场)。播完只认服务端
      // 队列级 ended(见下方快照解析),那是唯一权威证据。
      if (effectiveStatus.active) {
        _wasActivePlaying = true;
        // 设备已在用户命令后恢复活跃播放:清除命令标记,恢复自然播完判定能力。
        if (_userCommandSincePlaying) _userCommandSincePlaying = false;
      }

      // ==================== 轻量轮询（SPEC §12.1 根治） ====================
      // 队列权威在后端，但**不必每 2s 拉整队**：`GET /peers/:id/queue` 本来就支持
      // `offset`/`size`，且 `total`/`currentIndex`/`playMode`/`ended`/`isActive`/
      // `currentMedia` 全在响应外层（不随分页丢失）。
      // 实测 100 首队列：全量 26 061B → `?offset=start&size=1` **546B（≈48×）**；
      // 5000 首量级由 ~2MB/次 降到 **<1KB/次**（此前 25s 超时就是在给 2MB 快照兜底）。
      // 拉取策略：
      //   - 常规 tick：`size=1` 只取**当前槽位那一首**（UI 的曲目/歌词/相邻关系用它）；
      //   - 补拉全量：镜像为空、或服务端 `total` ≠ 本地长度（队列被增删）、
      //     或调用方显式要求（本地刚改过队列结构 → `pollOnce(fullQueue: true)`）。
      // 残留：外部改队列且 total 不变时轻量路径抓不到（对齐前端 startCastPoll 的
      // 数据形状，需真机实测"远端设备上一曲/下一曲"后再定轮次兜底）。
      var idx = state.castIndex;
      var mode = state.playMode;
      var items = state.castQueue;
      // 断网恢复后的第一拍强制全量：轻量路径只换「当前槽位那一首」，靠 `total`
      // 判断队列是否变化。断网期间设备那边如果换过歌又换回来（total 没变），
      // 轻量路径抓不到 → 歌名/歌手/歌词要错到下一次真换歌为止。
      var needFull = fullQueue || items.isEmpty || state.offline;
      var knownTotal = items.length;
      // 服务端权威洗牌序列(镜像)。轻量路径也会带下来(shuffleOrder/shufflePos
      // 都在响应外层,不随分页丢失),所以每次 tick 都能对齐,不必补拉全量。
      var shuffleOrder = state.shuffleOrder;
      var shufflePos = state.shufflePos;

      /// 从快照外层解析权威洗牌序列(缺失/类型不对则保持原值)。
      void readShuffle(Map<String, dynamic> s) {
        final rawOrder = s['shuffleOrder'];
        if (rawOrder is List) {
          shuffleOrder = rawOrder
              .whereType<num>()
              .map((e) => e.toInt())
              .toList(growable: false);
        }
        final sp = s['shufflePos'];
        if (sp is num) shufflePos = sp.toInt();
      }

      Future<Map<String, dynamic>?> fetchQueue({required bool full}) async {
        final res = await client
            .getRaw(
              '$base/queue',
              queryParameters: full
                  ? null
                  : <String, String>{'offset': '$knownTotal', 'size': '1'},
            )
            .timeout(const Duration(seconds: 25));
        return res is Map ? res.cast<String, dynamic>() : null;
      }

      var snap = await fetchQueue(full: needFull);
      // 二次校验:两次 HTTP 请求期间控制目标可能已切换/回本机,再确认一次,
      // 防止把旧 peer 的队列镜像到刚恢复的本地播放状态上。
      if (state.activePeer?.peerId != peerId) return;

      if (snap != null) {
        final si = (snap['currentIndex'] as num?)?.toInt() ?? -1;
        final total = (snap['total'] as num?)?.toInt() ?? 0;
        final sm = snap['playMode'];
        if (sm is String && sm.isNotEmpty) mode = sm;
        readShuffle(snap);
        final raw = snap['items'];
        final edge = raw is List
            ? raw.whereType<Map<String, dynamic>>().toList()
            : const <Map<String, dynamic>>[];

        if (!needFull && total != items.length) {
          // 服务端队列长度变了（外部增删）→ 补拉全量重建镜像。
          needFull = true;
        } else if (!needFull &&
            edge.length == 1 &&
            si >= 0 &&
            si < items.length) {
          // 轻量路径：把**当前槽位那一首**换成服务端权威版本。
          // 注意顺序 —— si 是服务端权威游标，必须先从快照读出，再覆盖槽位值；
          // 反过来会把刚写入的权威曲目又按旧扇区取出来。
          final updated = List<Map<String, dynamic>>.of(items);
          updated[si] = edge.first;
          items = updated;
        }

        if (needFull) {
          snap = await fetchQueue(full: true);
          if (state.activePeer?.peerId != peerId) return;
          if (snap != null) {
            final rawFull = snap['items'];
            if (rawFull is List) {
              items = rawFull.whereType<Map<String, dynamic>>().toList();
            }
            final siFull = (snap['currentIndex'] as num?)?.toInt() ?? si;
            final smFull = snap['playMode'];
            if (smFull is String && smFull.isNotEmpty) mode = smFull;
            readShuffle(snap);
            if (siFull >= 0 && siFull < total && items.isNotEmpty) idx = siFull;
          }
        }

        if (si >= 0 && si < total && items.isNotEmpty) {
          idx = si;
          // 后端权威:镜像队列 + 游标到本地,迷你条/歌词/相邻关系跟随设备。
          // 投屏期间本地保持暂停,不触发本地播放。
          ref.read(playerProvider.notifier).syncQueueForCast(items, si);
        } else {
          // 目标空闲(无活跃队列):游标置 -1 → targetIdle 派生为 true,
          // Now 区显示「未在播放」,不残留上一首歌/上一目标的镜像。
          idx = -1;
        }
      }

      // 整轮播完(权威判据):服务端队列级 ended=true 且已停止。endOfQueueCount +1 供
      // 随机歌曲「播完自动换一批」等场景监听。前置条件与旧实现一致(确实播过 + 期间
      // 无用户命令),只是证据从「设备掉了一拍 active」换成队列自己的 ended —— 后者
      // 只在队列真正走完时置位(QueueController.markEnded),设备停/桥重建不会置位。
      if (snap != null) {
        final serverEnded = snap['ended'] == true;
        final serverActive = snap['isActive'] == true;
        if (serverEnded &&
            !serverActive &&
            _wasActivePlaying &&
            !_userCommandSincePlaying) {
          final endedCount = state.endOfQueueCount + 1;
          state = state.copyWith(endOfQueueCount: endedCount);
          Logger.infoWithTag(
            'CAST',
            'queue naturally ended (server ended), count=$endedCount',
          );
          // 一次整轮只计一次;重新起播后由 serverActive 分支重新武装。
          _wasActivePlaying = false;
        } else if (serverActive) {
          _wasActivePlaying = true;
        }
      }

      // 成功:回落基准间隔,清除离线标记。
      if (state.offline) {
        Logger.infoWithTag(
          'CAST-PEER',
          'poll recovered after $_failureCount failures '
              '(peer=$peerId, resyncing queue=${items.length} index=$idx '
              'playing=${effectiveStatus.playing} '
              'position=${effectiveStatus.positionSeconds}s)',
        );
      }
      _failureCount = 0;
      _pollInterval = const Duration(seconds: 2);
      // 队列补拉又是数秒 await:落地前再验一次令牌与控制目标,过期作废。
      if (!_mounted || seq != _tickSeq || state.activePeer?.peerId != peerId) {
        return;
      }
      // MA 对齐(2026-09-22 去掉固定 6s 窗,与 HA 卡片同款):位置陈旧只用两个精确判据 ——
      // ①因果:seek 响应返回(服务端锚点已落位)**之前发起**的状态拉取,数据可能早于
      //   seek → 丢弃。设备型 peer(无 reportedAt)只靠这一条:精确、无窗口。
      // ②采样:带 reportedAt 的客户端实例,采样时刻早于 seek 下发 → 未含 seek 结果;
      //   时钟 sanity:reportedAt 与本机偏差 >120s 视为不可信,只按 ① 判定。
      final fetchStale =
          _seekAckAtMs > 0 &&
          _pollStartedAtMs > 0 &&
          _pollStartedAtMs < _seekAckAtMs;
      final sampleStale =
          _seekIssuedAtMs > 0 &&
          effectiveStatus.reportedAtMs != null &&
          (DateTime.now().millisecondsSinceEpoch -
                      effectiveStatus.reportedAtMs!)
                  .abs() <
              120000 &&
          effectiveStatus.reportedAtMs! < _seekIssuedAtMs;
      final staleAfterSeek = fetchStale || sampleStale;
      // 重投间隙 TRANSITIONING-0 屏蔽:ack 之后、设备真正起播之前,读数是"还没开始"
      // 而不是"回到开头"。此时采纳 0 会把进度条/歌词拽回开头(用户观感"从头播放")。
      // 只挡"非播放态 + 约等于 0"的采样;PLAYING 态的位置一律采纳(设备真在播);
      // 落位(采纳到目标附近)/换歌(idx 变)/超 10s 即解除,不困住正常播放。
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      var transientZeroAfterSeek = false;
      if (_seekTargetSeconds != null && _seekAckAtMs > 0) {
        // 超时解除见下方换歌/落位统一清理;这里只判"是否屏蔽本次 0 采样"。
        if (nowMs - _seekAckAtMs <= 10000 &&
            !effectiveStatus.playing &&
            effectiveStatus.positionSeconds <= 1.0) {
          transientZeroAfterSeek = true;
        }
      }
      // debug:进度条「拖完又跳回原位」的现场。这一行有 = 上报确实是 seek 之前
      // 采的样(护栏正常生效,该挡);拖动后仍跳回却**没有**这一行 = 护栏没拦住
      // (reportedAt 缺失 / 窗口过期 / 标记没置上),才是真 bug。
      if (staleAfterSeek) {
        Logger.debugWithTag(
          'CAST-PEER',
          '[seek-guard] dropping stale report reported=${effectiveStatus.positionSeconds}s'
              ' reportedAt=${effectiveStatus.reportedAtMs} seekIssuedAt=$_seekIssuedAtMs'
              ' since seek ${DateTime.now().millisecondsSinceEpoch - _seekIssuedAtMs}ms'
              '(keeping optimistic ${state.smoothPositionSeconds}s)',
        );
      }
      // 音量/静音同样来自远端周期上报,连续拖动会被上一拍的值顶掉(详见
      // _applyVolumeShadow)。设备型 peer 无 reportedAt → 原样,不受影响。
      final mergedStatus = _applyVolumeShadow(effectiveStatus);
      final keepOptimistic = staleAfterSeek || transientZeroAfterSeek;
      if (transientZeroAfterSeek) {
        Logger.debugWithTag(
          'CAST-PEER',
          '[seek-guard] masking TRANSITIONING-0 report after seek '
              '(keeping optimistic ${state.smoothPositionSeconds}s, target=$_seekTargetSeconds)',
        );
      }
      // 落位:采纳到目标附近即解除屏蔽,恢复正常采样。
      if (_seekTargetSeconds != null &&
          !transientZeroAfterSeek &&
          _projectPolledPosition(mergedStatus) >= _seekTargetSeconds! - 2) {
        _seekTargetSeconds = null;
      }
      // 换歌:旧 seek 标记(下发时刻/ack/目标)属于上一首,新歌开头的正常 0 采样
      // 若被旧窗口屏蔽会冻住进度。卡片同款清理(见 _applyStatus 换歌分支)。
      // 注意只在换歌时清 issued/ack:它们靠 reportedAt 自限,超时不清;
      // _seekTargetSeconds 额外加 10s 超时(超时不落位就恢复正常采样)。
      if (idx != state.castIndex) {
        _seekIssuedAtMs = 0;
        _seekAckAtMs = 0;
        _seekTargetSeconds = null;
      } else if (_seekTargetSeconds != null &&
          _seekAckAtMs > 0 &&
          DateTime.now().millisecondsSinceEpoch - _seekAckAtMs > 10000) {
        _seekTargetSeconds = null;
      }
      state = state.copyWith(
        status: mergedStatus,
        // 客户端实例的 position 是周期上报的采样,必须按 reportedAt 外推到此刻;
        // 直接写采样值会让进度条/歌词每两轮回退一次(详见 _projectPolledPosition)。
        smoothPositionSeconds: keepOptimistic
            ? state.smoothPositionSeconds
            : adoptPolledPosition(
                projected: _projectPolledPosition(mergedStatus),
                local: state.smoothPositionSeconds,
                // 换歌那一拍不走防抖:新曲起点必须原样采纳(见纯函数同曲判据)。
                sameSong: idx == state.castIndex,
              ),
        castIndex: idx,
        playMode: mode,
        castQueue: items,
        offline: false,
        shuffleOrder: shuffleOrder,
        shufflePos: shufflePos,
      );
    } on TimeoutException {
      _handlePollFailure();
    } catch (e) {
      // 网络/权限失败:退避,连续失败置离线。
      Logger.debugWithTag('CAST-PEER', 'pollOnce failed: $e');
      _handlePollFailure();
    }
  }

  /// 轮询失败：**只标「连不上」，绝不改写设备状态**。
  ///
  /// 旧实现连续失败 3 次就 `status: const PeerStatus()` 整份清零，等于把「这次
  /// 没请求到」当成「设备已经停了」。退到后台后（Wi-Fi 进省电 / 进程被压）内网
  /// 请求超时，三条读数线就在同一刻一起冻死：
  ///   - `playing` 变 false → `nextSmoothPosition` 首行直接返回原值（进度冻住）；
  ///   - `duration` 变 0 → 通知栏进度条失去刻度，系统也不再按 speed 外推；
  ///   - `castQueue` / `castIndex` 不再更新 → 歌名、歌手、歌词停在最后一首，
  ///     设备那边切歌了客户端也看不见。
  /// 而回前台网络恢复后状态又被真值填回来 —— 这正是「退后台几秒后整块冻结、
  /// 回前台立刻正常」的成因。
  ///
  /// 断网期间唯一正确的读数就是「最后一次已知状态 + 按 playing 继续外推」：
  /// 真值恢复后第一拍即被校正，误差只存在于断网这一段。代价是设备真的停了而我们
  /// 又恰好断网时会「多演一会儿」—— 这比网络一抖就整块冻死好得多。
  void _handlePollFailure() {
    _failureCount++;
    final wasOffline = state.offline;
    if (_failureCount >= kPeerOfflineFailureThreshold && !wasOffline) {
      // 只置标记：status / smoothPositionSeconds / castQueue / castIndex 全部原样保留。
      state = state.copyWith(offline: true);
      Logger.warnWithTag(
        'CAST-PEER',
        'poll failed $_failureCount times → offline '
            '(keeping last known state: playing=${state.status.playing} '
            'position=${state.smoothPositionSeconds}s '
            'duration=${state.status.durationSeconds}s '
            'index=${state.castIndex} queue=${state.castQueue.length})',
      );
    }
    // 离线期间固定快重试；未到阈值时才按 2→4→8 翻倍（上限压到 8s，别把
    // 「偶尔失败一次」也拖成十几秒的盲区）。
    _pollInterval = state.offline
        ? kPeerOfflinePollInterval
        : Duration(seconds: (_pollInterval.inSeconds * 2).clamp(2, 8));
  }

  Future<dynamic> _post(String action, {Object? data, Duration? budget}) async {
    final peerId = state.activePeer?.peerId;
    final client = ref.read(subsonicApiClientProvider);
    if (peerId == null) return null;
    _markUserCommand();
    final timeout = budget ?? const Duration(seconds: 8);
    try {
      return await client
          .postRaw(
            '/rest/api/v1/peers/${Uri.encodeComponent(peerId)}/$action',
            data: data,
            receiveTimeout: budget,
          )
          .timeout(timeout);
    } catch (e) {
      Logger.debugWithTag('CAST-PEER', '_post($action) failed: $e');
      return null;
    }
  }

  /// 标记「客户端发出过传输命令」,抑制队列自然播完的误判。
  void _markUserCommand() => _userCommandSincePlaying = true;
}

/// 具体实现类：装配三个分段 mixin（发现 / 会话 / 队列），并承载**静态入口**。
///
/// 静态成员（[debugAwaitCredentials] / [kPeerIdWaitBudget]）必须声明在本类自身：
/// Dart 的静态成员不继承，测试里 `CastPeerController.kPeerIdWaitBudget` 这类经子类名
/// 的访问只认「声明在本类的静态」—— 声明在基类会得到 CFE `Member not found`
/// （flutter analyze 不报，但 flutter test 编译期必炸）。
class CastPeerController extends CastPeerControllerBase
    with CastPeerDiscovery, CastPeerSession, CastPeerQueue {
  /// 【测试钩子】绕开 `flutter test` 下「等凭证就绪」的短路,走真实等待路径。
  /// 生产恒为 false:测试环境不装配凭证链,等待会空转,所以默认零等待;
  /// 用它可以验证 Opt-2「首发注册前先等凭证就绪」的等待与顺序语义。
  @visibleForTesting
  static bool debugAwaitCredentials = false;

  /// 等待注册落地的预算:超过即放弃等待(恢复流程回退本地会话)。
  /// 正常情况注册在几十 ms 内完成,该预算只是异常路径(服务端不可达 / 未登录)
  /// 的兜底上限 —— 把历史 4s 空转轮询的「最坏等待」压到事件驱动的最短必要等待。
  static const Duration kPeerIdWaitBudget = Duration(milliseconds: 1500);
}

final castPeerControllerProvider =
    NotifierProvider<CastPeerController, CastPeerState>(CastPeerController.new);

/// 当前控制目标名称(本机 / 设备名),供迷你条与全屏反馈。
final castTargetNameProvider = Provider<String>((ref) {
  return ref.watch(castPeerControllerProvider).targetName;
});

/// 是否处于投屏控制态(选中了远端 peer 即视为投屏控制中)。
final isCastingProvider = Provider<bool>((ref) {
  return ref.watch(
    castPeerControllerProvider.select((s) => s.activePeer != null),
  );
});

/// 单个 peer 的实时队列摘要(FutureProvider.family):「流转播放」弹窗
/// 每个设备行 watch 自己的 peerId,打开弹窗即拉、autoDispose 自动回收。
/// 刷新时 invalidate 全部条目;失败保留上一次结果(按「未知/未在播放」展示)。
///
/// **流式轮询(2026-09-10)**:原先是一次性 FutureProvider,拉一次缓存到死,
/// MINI 弹窗与桌面歌词设备行显示的都是「打开瞬间的快照」——歌曲切了界面
/// 不跟着变(用户实测反馈)。改为 StreamProvider:**有监听者期间每 5s 重拉**,
/// 弹窗关闭(autoDispose 无人监听)轮询自动停止;MINI 弹窗的 PeerCastRow
/// 直接 watch 即得实时数据,无需各处另起定时器。
final peerNowPlayingProvider = StreamProvider.autoDispose
    .family<PeerNowPlaying?, String>((ref, peerId) async* {
      final controller = ref.read(castPeerControllerProvider.notifier);
      PeerNowPlaying? last;
      while (true) {
        final now = await controller.fetchPeerNowPlaying(peerId);
        // 拉取失败(设备离线/网络抖动)保留上一次结果,不让界面闪「状态未知」。
        if (now != null) last = now;
        yield now ?? last;
        await Future<void>.delayed(const Duration(seconds: 5));
      }
    });
