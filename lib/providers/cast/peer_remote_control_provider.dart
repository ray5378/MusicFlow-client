import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/data/models/peer.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/providers/cast/cast_peer_state.dart';
import 'package:musicflow_client/providers/api/api_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';

/// 拉全队的预算:与 cast_peer_provider 的 kQueueFetchBudget 同量级(3000+ 首的
/// items 是 MB 级 body,全局 30s 不够)。此处独立定义,避免与 cast_peer_provider
/// 形成循环 import(那边会反向引用本文件)。
const Duration _queueFetchBudget = Duration(seconds: 60);

/// 本端实例最近一次「被遥控」的记录(仅供 UI/日志观察,不参与仲裁)。
class PeerRemoteControlState {
  const PeerRemoteControlState({this.lastAction, this.lastAt});

  /// 最近一次应用的远端动作:play / pause / next / prev / seek / volume / queue。
  final String? lastAction;
  final DateTime? lastAt;
}

/// 本机实例的「被遥控」接收端 —— 服务端(Web / HA / 另一台客户端) → 本端。
///
/// 服务端遥控另一台本机播放端时,通过 WS **定向**投递(按 userId + clientId 精确
/// 匹配连接,见后端 `services/ws` 的 `sendToLocalPeer`),所以本端只需处理两类消息:
///
/// - `peer_command`      : 传输指令 play/pause/stop/next/prev/seek/volume → 立即执行。
///   这类动作**不写队列**,因此必须靠定向下发,不能靠队列广播。
/// - `peer_queue_changed` : 服务端**权威队列**变更(Web 端点了歌 / 清空 / 换模式)→ 跟随。
///   队列类操作由服务端直接写权威队列(服务端是本机队列的唯一真源),本端只负责
///   「发现不一致就跟上」。
///
/// ## 为什么用「内容比对」而不是时间戳/抑制窗口
///
/// 本端自己上报也会触发同一条广播(服务端向所有可见连接推)。用内容比对:
/// 自己造成的变更 → 服务端内容与本地逐项一致 → 什么都不做;只有真的不一致
/// (外部改的)才跟随。跟随本身会再次触发上报,但那时两端已一致,不会形成回环。
///
/// 注意:本仓库已有「本端作为遥控器去遥控别人」(cast_peer_provider 的
/// playQueueOnPeer 等);本类是其**反向** —— 本端作为**被遥控方**。
class PeerRemoteControlNotifier extends Notifier<PeerRemoteControlState> {
  // ADR-2 阶段 3b：StateNotifier → Notifier 迁移（cast 域迁移的一部分）。
  // 为什么改用继承来的 `ref` getter：`NotifierProvider(PeerRemoteControlNotifier.new)`
  // 要求零参 create，原「单参 Ref 构造」的类型 `Function(Ref)` 不可赋给
  // `Function()`，保留老构造函数会直接编译不过。
  // 「存活」语义用 `_mounted` + ref.onDispose 仿真（对齐 cast_peer_provider.dart /
  // crossfade_provider.dart 的 ADR-2 阶段 3b 先例）。2.6 的 Notifier 不透出
  // StateNotifier.mounted；本类原无 dispose 覆写（StateNotifier 的 super.dispose
  // 仅清空监听），故 onDispose 只置 _mounted，无其它资源需要释放。
  bool _mounted = true;

  @override
  PeerRemoteControlState build() {
    _mounted = true;
    ref.onDispose(() => _mounted = false);
    return const PeerRemoteControlState();
  }

  static const _tag = 'PEER-REMOTE';

  /// 本端实例的对外 peerId(打码形式,注册成功时由 cast_peer_provider 注入)。
  /// 与服务端广播里 `peer_id` 同形 —— 用它筛出「发给本端实例」的队列广播。
  String? _selfPeerId;

  /// 「摘要态下按需拉全队」的在途标记:同一条广播会被投递两次(2026-09-15 实测
  /// 客户端日志成对出现),不做在途去重就会拉两趟 MB 级队列并起播两次。
  bool _adoptingQueue = false;

  /// 注册成功 / 拿到本端 peerId 时注入(见 CastPeerController._registerSelf)。
  void noteSelfPeerId(String peerId) {
    if (peerId.isEmpty || peerId == _selfPeerId) return;
    _selfPeerId = peerId;
    Logger.debugWithTag(_tag, 'bound to self peer: $peerId');
  }

  /// 本端是否正作为遥控端遥控别的设备(cast_peer_controller 在
  /// switchTo/backToLocal 时注入 —— 避免反向 import 造成循环)。
  /// true 期间本机队列镜像已停写,服务端那份本机队列必然陈旧。
  bool _selfRemoteControlling = false;

  /// 当前遥控目标的**裸设备 id**（去掉 group:/ug: 前缀）—— 用来匹配服务端
  /// `player_state_changed` 的 `device_id`（那个字段永远是裸 id）。
  String? _activeDeviceId;

  /// 命中当前目标时触发一次即时刷新：由 cast 控制器注入（那边反向 import 本文件，
  /// 这里 import 回去会成环，沿用 noteSelfPeerId 的注入惯例）。
  Future<void> Function()? _deviceStatePoller;

  /// 推送节流：服务端每次采样都会广播，避免把 2s 轮询变成高频轮询。
  int _lastDeviceStateAtMs = 0;

  /// 音量/静音回显的独立节流：与设备状态推送分开，避免两类推送互相吞掉。
  int _lastPeerVolumeAtMs = 0;

  /// 记录当前遥控目标（切换目标 / 回本机时由 cast 控制器调用）。
  void noteActiveDeviceId(String? peerId) {
    final bare = _bareDeviceId(peerId);
    if (bare == _activeDeviceId) return;
    _activeDeviceId = bare;
    _lastDeviceStateAtMs = 0;
  }

  /// 注入「立刻刷新一次」的动作（对应 CastPeerController.pollOnce）。
  void noteDeviceStatePoller(Future<void> Function() fn) {
    _deviceStatePoller = fn;
  }

  static String _bareDeviceId(String? id) =>
      (id ?? '').replaceFirst(RegExp(r'^(ug|group):'), '');

  /// 见 [_selfRemoteControlling]。
  void noteSelfRemoteControlling(bool value) {
    if (value == _selfRemoteControlling) return;
    _selfRemoteControlling = value;
    Logger.debugWithTag(_tag, 'self remote controlling: $value');
  }

  /// 服务端推送消息入口(由 WS 客户端转发,见 random_songs_push_provider)。
  Future<void> handleServerMessage(Map<String, dynamic> msg) async {
    switch (msg['type']) {
      case 'peer_command':
        await _handleCommand(msg);
      case 'peer_queue_changed':
        await _handleQueueChanged(msg);
      case 'player_state_changed':
        await _handleDeviceState(msg);
      case 'peer_volume_changed':
        await _handlePeerVolumeChanged(msg);
      default:
        return;
    }
  }

  /// 设备族状态推送（服务端每次采样 + **新曲出声那一刻**都会广播）。
  ///
  /// 只做一件事：命中当前遥控目标就立刻刷新一次。为什么必须它 ——
  /// 远端进度原本只靠 2s 轮询，切歌瞬间服务端已经是 position=0，但最坏要等
  /// 两秒才被拉到，界面第一眼就成了「02 秒」（用户报「新曲不是从 00 秒开始」）。
  Future<void> _handleDeviceState(Map<String, dynamic> msg) async {
    final deviceId = (msg['device_id'] as String?) ?? '';
    final active = _activeDeviceId;
    if (deviceId.isEmpty || active == null || active.isEmpty) return;
    if (_bareDeviceId(deviceId) != active) return;
    final poller = _deviceStatePoller;
    if (poller == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastDeviceStateAtMs != 0 && now - _lastDeviceStateAtMs < 300) return;
    _lastDeviceStateAtMs = now;
    await poller();
  }

  /// 音量/静音回显：HA 卡片 / WEB / 其它端 / MA 外部改了当前遥控目标的音量后，
  /// 服务端写后广播 peer_volume_changed（四协议统一 + MA 外部变更回灌）。命中当前
  /// 目标就立刻刷一次，不必等下一轮 2s 的 /status 轮询。
  ///
  /// 不直接写 state.status：音量有 _volumeCommandAtMs 乐观窗口、静音有回读一致性
  /// 兜底（见 cast_peer_session 的 setVolume/setMuted），自己下发的广播若直接落
  /// status 会与拖拽下发窗口打架。触发 pollOnce 走同一条 _applyVolumeShadow /
  /// 静音回读保护：既拿到外部权威值，又不把本地乐观值顶回旧值。
  Future<void> _handlePeerVolumeChanged(Map<String, dynamic> msg) async {
    final peerId = (msg['peer_id'] as String?) ?? '';
    final active = _activeDeviceId;
    if (peerId.isEmpty || active == null || active.isEmpty) return;
    // 服务端 peer_id 已打码；设备 peer(sendspin:/airplay:/dlna:/group:)原样透传，
    // 与 noteActiveDeviceId 存的裸 id 同口径 —— 沿用 _bareDeviceId 归一。
    if (_bareDeviceId(peerId) != active) return;
    final poller = _deviceStatePoller;
    if (poller == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastPeerVolumeAtMs != 0 && now - _lastPeerVolumeAtMs < 300) return;
    _lastPeerVolumeAtMs = now;
    await poller();
  }

  // ==================== 传输指令 ====================

  Future<void> _handleCommand(Map<String, dynamic> msg) async {
    final action = (msg['action'] as String?) ?? '';
    final raw = msg['payload'];
    final payload = raw is Map
        ? raw.cast<String, dynamic>()
        : const <String, dynamic>{};
    final player = ref.read(playerProvider.notifier);
    try {
      switch (action) {
        case 'play':
          await player.play();
        case 'pause':
        case 'stop':
          await player.pause();
        case 'next':
          await player.next();
        case 'prev':
          await player.previous();
        case 'seek':
          final seconds = _asDouble(payload['seconds']);
          if (seconds == null) return;
          await player.seek(
            Duration(milliseconds: (seconds * 1000).round()),
          );
        case 'volume':
          final volume = _asDouble(payload['volume']);
          if (volume == null) return;
          // 服务端音量是 0-100,本机 just_audio 是 0..1。
          await player.setVolume((volume / 100).clamp(0.0, 1.0));
        default:
          Logger.debugWithTag(_tag, 'unknown remote command: $action');
          return;
      }
      if (_mounted) {
        state = PeerRemoteControlState(
          lastAction: action,
          lastAt: DateTime.now(),
        );
      }
      Logger.infoWithTag(_tag, 'applied remote command: $action');
    } catch (e) {
      Logger.warnWithTag(_tag, 'apply remote command failed: $action', e);
    }
  }

  // ==================== 权威队列跟随 ====================

  Future<void> _handleQueueChanged(Map<String, dynamic> msg) async {
    // 广播是发给所有可见连接的,先确认这条是不是本端实例的(peer_id 用对外
    // 打码形式,与注册时拿到的 peerId 同形 —— register 返回的就是打码值)。
    final peerId = (msg['peer_id'] as String?) ?? '';
    final mine = _selfPeerId;
    if (peerId.isEmpty || mine == null || mine.isEmpty || peerId != mine) return;

    final raw = msg['queue'];
    if (raw is! Map) {
      Logger.debugWithTag(_tag, 'queue broadcast without queue map, ignore');
      return;
    }
    final queue = raw.cast<String, dynamic>();
    // 遥控远端期间:本机队列镜像已停写,服务端那份本机队列必然陈旧;此刻到达
    // 的广播与本地比对必然「有差异」,照常 _follow 会在本机 playQueue 强制起播
    // (v5.1.7 启动自动选中与会话恢复竞态实测:关着「打开时自动播放」仍出声,
    // 且 UI 在遥控模式、播放/暂停按钮控制的是远端 → 本机声音失控)。只有带
    // 「起播起点」的广播才是其它端主动流转/推送给本机的,照常采纳。
    if (_selfRemoteControlling && _startPositionOf(queue) == null) {
      Logger.debugWithTag(
        _tag,
        'queue broadcast while remote-controlling without start position '
        '(stale echo), skip',
      );
      return;
    }
    // 判定留痕:跟随一旦触发就会在本机 playQueue/playSong(出声!),必须能回答
    // "这次跟随是谁触发的". items/total/index/mode 四件套全打出来。
    final local = ref.read(playerProvider);
    final total = _asInt(queue['total']);
    final index = _asInt(queue['currentIndex']);
    final mode = queue['playMode']?.toString();
    if (_sameAsLocal(local, queue)) {
      Logger.debugWithTag(
        _tag,
        'queue broadcast matches local, skip (self-echo) '
        'total=$total index=$index mode=$mode localLen=${local.queue.length} '
        'localIndex=${local.currentIndex}',
      );
      return; // 自己上报造成的
    }
    Logger.infoWithTag(
      _tag,
      'queue broadcast DIFFERS from local, follow '
      'total=$total index=$index mode=$mode localLen=${local.queue.length} '
      'localIndex=${local.currentIndex} localMode=${local.playbackMode}',
    );
    await _follow(queue);
  }

  /// 与服务端权威快照逐项比对:歌曲 id 序列 + 当前游标 + 播放模式。
  bool _sameAsLocal(PlayerState local, Map<String, dynamic> queue) {
    // 带「起播起点」的快照一律当差异:即便歌曲序列 / 游标 / 播放模式全一致,
    // 本机此刻也还没落到那个进度上。按自回声跳过会把流转过来的起点丢掉,
    // 表现就是「流转完从头播」——正是本次要修的现象。
    final startPos = _startPositionOf(queue);
    if (startPos != null) return false;
    final items = queue['items'];
    if (items is! List) return true; // 拿不到内容 → 保守不动作
    if (items.isEmpty) {
      // 大队列摘要:服务端 summarizeQueue 把 items 清空了,只剩外层元数据,
      // 无法逐项比对 → 退化为「外层三件套是否已一致」。一致即认定这条广播就是
      // 本端上报触发的(无需动作);不一致才当作外部改动去套用。
      final total = _asInt(queue['total']) ?? -1;
      if (total != local.queue.length) return false;
      final idx = _asInt(queue['currentIndex']) ?? -1;
      if (idx != local.currentIndex) return false;
      final mode = queue['playMode']?.toString();
      return mode == null || mode == mapLocalPlayMode(local.playbackMode);
    }
    if (!_sameSongIds(items, local.queue)) return false;
    final index = _asInt(queue['currentIndex']) ?? -1;
    if (index != local.currentIndex) return false;
    final mode = queue['playMode']?.toString();
    if (mode != null && mode != mapLocalPlayMode(local.playbackMode)) return false;
    return true;
  }

  /// 只比 songId 序列(不比其他字段):判断服务端的 items 与本机镜像队列是不是
  /// 同一份歌单。是同一份时,任何差异都只可能是外层(模式 / 游标),不该整队重建。
  bool _sameSongIds(List<dynamic> items, List<Song> songs) {
    if (items.length != songs.length) return false;
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      if (it is! Map) return false;
      if ('${it['songId'] ?? ''}' != songs[i].id) return false;
    }
    return true;
  }

  Future<void> _follow(Map<String, dynamic> queue) async {
    final items = queue['items'];
    if (items is! List) return;
    final total = _asInt(queue['total']) ?? items.length;
    if (items.isEmpty && total > 0) {
      // 大队列:WS 摘要只带外层元数据(items 被服务端 summarizeQueue 清空)。
      // 外层字段一个都不能丢 —— 服务端 summarizeQueue 是 `{...q, items: []}`,
      // playMode / currentIndex 照常在。此前这里整条 return,连带把权威播放模式
      // 一起丢掉,于是「Web 端切了随机/顺序,客户端毫无反应」(用户 2026-09-15 实测)。
      Logger.debugWithTag(_tag, 'queue truncated (total=$total), apply outer fields only');
      final localLength = ref.read(playerProvider).queue.length;
      await _applyOuterFields(queue, localLength: localLength);
      // 长度对不上 → 服务端换的是**另一份队列**(Web 端点了别的歌单/整列表)。
      // 摘要里没有 items,不主动拉全队的话客户端会一直播着旧队列,表现为
      // 「Web 让客户端播这个歌单,客户端没反应」。故按需拉一次全队再整队播放。
      if (total != localLength) {
        await _adoptRemoteQueue(total, _startPositionOf(queue));
      }
      return;
    }
    final local = ref.read(playerProvider);
    if (items.isNotEmpty && _sameSongIds(items, local.queue)) {
      // 同一份歌单:差异只可能在外层(播放模式 / 游标)。绝不能走下面的整队重建 ——
      // 那会把正在播的这首歌从头重启(「切一下随机就重头放」)。只套外层。
      Logger.debugWithTag(_tag, 'same song sequence (${items.length} items), apply outer fields only');
      await _applyOuterFields(queue, localLength: local.queue.length);
      return;
    }
    final songs = <Song>[];
    for (final it in items) {
      if (it is Map) songs.add(queueItemToSong(it.cast<String, dynamic>()));
    }
    final player = ref.read(playerProvider.notifier);
    if (songs.isEmpty) {
      Logger.infoWithTag(_tag, 'remote cleared the queue');
      if (_mounted) {
        state = PeerRemoteControlState(lastAction: 'queue', lastAt: DateTime.now());
      }
      // 远端清空 = 全清 + 停止(与 DLNA 清队列语义一致)。不能用默认的
      // keepCurrent:true —— 那是本地清空按钮的语义,会把当前歌留下并镜像回
      // 服务端,表现为「Web 清空后客户端还剩一首」(用户 2026-09-15 实测)。
      await player.clearQueue(keepCurrent: false);
      // 清空也带权威模式(清队后服务端会回落 order),照常套用。
      await _applyPlayMode(queue);
      return;
    }
    final index =
        (_asInt(queue['currentIndex']) ?? 0).clamp(0, songs.length - 1);
    // 可听变更留痕:这一步会在本机出声(autoPlay 默认 true)。跟随误触发时,
    // 靠这行 + _handleQueueChanged 的 DIFF 行反推"谁让手机响的"。
    Logger.infoWithTag(
      _tag,
      'following authoritative queue (${songs.length} items, index=$index) '
      '→ playQueue audible, first=${songs.first.id} target=${songs[index].id}',
    );
    await player.playQueue(
      songs,
      startIndex: index,
      initialPosition: _startPositionOf(queue),
    );
    await _applyPlayMode(queue);
    if (_mounted) {
      state = PeerRemoteControlState(lastAction: 'queue', lastAt: DateTime.now());
    }
  }

  /// 摘要态(WS 只带外层字段)下把服务端权威队列**拉全**并整队接管。
  ///
  /// 触发条件:广播的 `total` 与本机镜像队列长度不一致 —— 说明服务端换的是另一份
  /// 队列(典型:Web 端在迷你播放器里点了某个歌单/整张专辑让本端播),此时光是套外层
  /// 字段不够,必须把 items 拿回来才能播。
  ///
  /// 只对**自己的**实例队列发一次:同一条广播会被投递两次,用 [_adoptingQueue]
  /// 做在途去重,避免两趟 MB 级拉取 + 两次起播。
  Future<void> _adoptRemoteQueue(
    int expectedTotal, [
    Duration? broadcastStartPosition,
  ]) async {
    final peerId = _selfPeerId;
    if (peerId == null || peerId.isEmpty) return;
    if (_adoptingQueue) return;
    _adoptingQueue = true;
    try {
      final client = ref.read(subsonicApiClientProvider);
      final data = await client
          .getRaw(
            '/rest/api/v1/peers/${Uri.encodeComponent(peerId)}/queue',
            receiveTimeout: _queueFetchBudget,
          )
          .timeout(_queueFetchBudget);
      if (data is! Map) return;
      final snap = data.cast<String, dynamic>();
      final rawItems = snap['items'];
      if (rawItems is! List || rawItems.isEmpty) return;
      // 拉回来的这一路可能已经过期(又换队列了):以服务端快照自身为准。
      final songs = <Song>[];
      for (final it in rawItems) {
        if (it is Map) songs.add(queueItemToSong(it.cast<String, dynamic>()));
      }
      if (songs.isEmpty) return;
      final index =
          (_asInt(snap['currentIndex']) ?? 0).clamp(0, songs.length - 1);
      // 可听变更留痕(同 _follow):整队接管会在本机出声。
      Logger.infoWithTag(
        _tag,
        'adopting remote queue (${songs.length} items, index=$index, expected=$expectedTotal) '
        '→ playQueue audible, target=${songs[index].id}',
      );
      await ref.read(playerProvider.notifier).playQueue(
        songs,
        startIndex: index,
        // 服务端 startPosition 是一次性的（localPlayFrom 广播后即删，其后任何
        // GET /queue 都不再带）。故优先用广播快照带下来的起点，拉回的快照仅作
        // 兜底 —— 否则大队列流转接管必然从 0 播。
        initialPosition: broadcastStartPosition ?? _startPositionOf(snap),
      );
      await _applyPlayMode(snap);
      if (_mounted) {
        state = PeerRemoteControlState(lastAction: 'queue', lastAt: DateTime.now());
      }
    } catch (e) {
      Logger.debugWithTag(_tag, 'adopt remote queue failed: $e');
    } finally {
      _adoptingQueue = false;
    }
  }

  /// 只套用队列快照的**外层权威字段**(不碰 items):播放模式,以及「同一份队列内
  /// 的游标跳转」。
  ///
  /// 游标跳转仅在 `total == 本机镜像队列长度` 时套用 —— 长度一致说明两端是同一份
  /// 队列(本端曾把它镜像上去),此时能直接用本机镜像里的那首歌定位,无需拉全队;
  /// 长度不一致说明服务端换了整份队列(如 Web 点了别的歌单),那必须走分页拉取
  /// (留待后续),此处不猜。
  Future<void> _applyOuterFields(
    Map<String, dynamic> queue, {
    required int localLength,
  }) async {
    await _applyPlayMode(queue);
    final startPos = _startPositionOf(queue);
    final total = _asInt(queue['total']) ?? -1;
    final index = _asInt(queue['currentIndex']) ?? -1;
    final player = ref.read(playerProvider);
    // 流转带过来的起点:游标不变(同一首)时不能走「index == currentIndex 就返回」——
    // 那正好是「同队同曲、只是进度不同」的场景,必须本机 seek 落位。
    if (startPos != null &&
        total == localLength &&
        index >= 0 &&
        index < player.queue.length &&
        index == player.currentIndex) {
      Logger.infoWithTag(
        _tag,
        'apply transferred start position '
        '${startPos.inMilliseconds}ms on index=$index (cursor unchanged)',
      );
      await ref.read(playerProvider.notifier).seek(startPos);
      if (_mounted) {
        state = PeerRemoteControlState(lastAction: 'queue', lastAt: DateTime.now());
      }
      return;
    }
    if (total != localLength || index < 0 || index >= player.queue.length) return;
    if (index == player.currentIndex) return;
    // 可听变更留痕:游标跟随会 playSong(autoPlay 默认 true)在本机出声。
    // 13:34:50 实锤就是这行在回声/过期快照下播了鼓楼。若只想静默对齐游标,
    // 不要调这里 —— 调 playSong 时显式 autoPlay:false。
    Logger.infoWithTag(
      _tag,
      'remote moved cursor to index=$index '
      '→ playSong audible, from=${player.currentSong?.id} to=${player.queue[index].id}',
    );
    // 必须把**整份队列**一起传回去:playSong 的签名是 `queue ?? [song]`,不传 queue
    // 会把这 3000+ 首的队列就地清成一首 —— 而且 `_watchLocalQueue` 会以 full:true 把
    // 这个「一首歌的队列」镜像回服务端,权威队列随之塌成 1 首,连带把别端也带崩。
    // (2026-09-15 真机实测到该坍缩:queueLen 3217 → 1。)
    await ref.read(playerProvider.notifier).playSong(
          player.queue[index],
          queue: player.queue,
          index: index,
          initialPosition: startPos,
        );
    if (_mounted) {
      state = PeerRemoteControlState(lastAction: 'queue', lastAt: DateTime.now());
    }
  }

  /// 套用服务端权威播放模式(order / all / one / shuffle)。
  /// 这是「Web 端点了模式按钮 → 被遥控的客户端跟着切」的落点。
  Future<void> _applyPlayMode(Map<String, dynamic> queue) async {
    final mode = _parsePlayMode(queue['playMode']?.toString());
    if (mode == null) return;
    if (ref.read(playerProvider).playbackMode == mode) return;
    Logger.infoWithTag(_tag, 'apply authoritative play mode: ${queue['playMode']}');
    await ref.read(playerProvider.notifier).setPlaybackMode(mode);
  }

  /// 服务端快照里的「本次起播起点」(秒)。只在流转 / 带进度起播时**一次性**下发
  /// (见后端 QueueSnapshot.startPosition);缺省或非正数 → null(按从头播处理)。
  /// [D-013] 服务端载荷字段先 `is num` 判型再取值，畸形载荷（字符串等）
  /// 不再抛 TypeError 打断整条 handleServerMessage。
  static double? _asDouble(Object? v) => v is num ? v.toDouble() : null;
  static int? _asInt(Object? v) => v is num ? v.toInt() : null;

  static Duration? _startPositionOf(Map<String, dynamic> queue) {
    final s = _asDouble(queue['startPosition']);
    if (s == null || !s.isFinite || s <= 0) return null;
    return Duration(milliseconds: (s * 1000).round());
  }

  static PlaybackMode? _parsePlayMode(String? raw) => switch (raw) {
        'shuffle' => PlaybackMode.shuffle,
        'one' => PlaybackMode.one,
        'all' => PlaybackMode.all,
        'order' => PlaybackMode.order,
        _ => null,
      };
}

final peerRemoteControlProvider = NotifierProvider<
    PeerRemoteControlNotifier, PeerRemoteControlState>(
  PeerRemoteControlNotifier.new,
);
