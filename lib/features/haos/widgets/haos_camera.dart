import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/utils/logger.dart';

import '../logic/haos_strings.dart';
import '../logic/camera_media3.dart';
import '../logic/icon_map.dart';
import '../models/haos_models.dart';
import '../state/haos_controller.dart';
import 'haos_icon.dart';
import 'haos_ui.dart';

/// 摄像头卡片可见性判定（纯函数，供渲染冻结 CI 直接断言）。
///
/// 三重门控必须**同时**成立才继续拉流渲染；任一不成立即停流：
/// * [routeCurrent]：所在路由未被其他路由覆盖（页面切换）；
/// * [pageVisible]：最近层 TickerMode 未被静音（含 AppVisibilityScope 的
///   托盘隐藏全局门控 windowOccludedProvider / 生命周期门控）；
/// * [rect]/[screen]：视口几何可见（滚出屏幕/窗口过小）。
/// [rect] 为 null 表示几何尚未就绪（首帧前），此时退回页面级门控，避免误停。
bool haosCameraVisible({
  required bool routeCurrent,
  required bool pageVisible,
  required Rect? rect,
  required Size screen,
}) {
  if (!routeCurrent || !pageVisible) return false;
  if (rect == null) return true;
  if (screen.isEmpty) return true;
  return rect.bottom > 0 &&
      rect.top < screen.height &&
      rect.right > 0 &&
      rect.left < screen.width;
}

/// 摄像头重连退避间隔（毫秒）：3/6/12/24/30s，超出档位后维持 30s 慢探活。
/// [attempt] 从 0 开始；[jitter] 限定 ±0.2，用于多卡错峰。
int haosCameraRetryDelayMs(int attempt, {double jitter = 0}) {
  const backoff = <int>[3000, 6000, 12000, 24000, 30000];
  final idx = attempt < 0
      ? 0
      : (attempt >= backoff.length ? backoff.length - 1 : attempt);
  final clamped = jitter < -0.2 ? -0.2 : (jitter > 0.2 ? 0.2 : jitter);
  return (backoff[idx] * (1 + clamped)).round();
}

/// 401 鉴权失效只允许立即刷令牌重试一次（与 Web 端 authRetryUsed 同构）；
/// 刷新后仍 401 则转入退避，避免 0ms 无限循环打爆后端。
bool haosCameraAuthRetryImmediate(bool authExpired, bool authRetryUsed) =>
    authExpired && !authRetryUsed;

/// 快照轮询判定（纯函数，供单测直接断言）：
/// 对齐 HA 前端 `hui-image.ts` 的 `UPDATE_INTERVAL = 10000`，冷流未就绪或起流失败
/// （[videoReady] 为 false）且卡片可见、HA 已连接、非编辑/预览时每 10s 刷新一次快照；
/// 实时流首帧到达（videoReady=true）即停。
bool haosCameraSnapshotPollNeeded({
  required bool videoReady,
  required bool visible,
  required bool connected,
  required bool editing,
  required bool preview,
}) =>
    !videoReady && visible && connected && !editing && !preview;

/// 快照轮询周期（毫秒）：对齐 HA 前端 hui-image.ts UPDATE_INTERVAL = 10000。
const int haosCameraSnapshotIntervalMs = 10000;

/// 摄像头卡片（实时流观看）：镜像 Web 端 CardCamera.vue。
///
/// 取流：HLS 代理 `/rest/api/v1/haos/camera/<id>/hls/master.m3u8`，请求需带
/// `Authorization: Bearer <jwt>`（见 [HaosController.buildCameraStream]）。
///
/// 播放后端按平台分流：
/// * Android：单 media3(ExoPlayer) 解码路径（对齐 HA 安卓官方客户端）——
///   原生 `HaosCameraEngine.kt` 逐项复刻 HA 官方 `ExoPlayerExt.initializePlayer`
///   （`setLiveMaxSpeed(8.0f)` + `LoadControl(0, 30000, 0, 0)`，低起播缓冲是
///   LL-HLS 快速出画的关键）与 `FrontendExoPlayerManager.playHls`（stop →
///   setMediaItem → playWhenReady → volume → prepare，单 Player 跨次复用）；
///   Dart 侧封装见 [HaosCameraMedia3Player]。与官方差异：MF 代理要求 Bearer
///   请求头 → `DefaultHttpDataSource.Factory`（官方为 HttpEngine/Cronet 三级
///   优选且不带自定义头）；渲染用 Flutter Texture（官方为 Compose 内嵌 PlayerView）。
/// * 背景：摄像头流是 HA `camera.stream` 原样转发的 **H.265/HEVC + LL-HLS
///   （fMP4 分片 + `#EXT-X-PART`）**。上一版 `video_player`（media3 1.9.2 但
///   默认 LoadControl 50s 缓冲 + 默认 live 配置）真机持续黑屏根因未定位，才
///   曾统一走 libmpv；本版按官方配置直连 media3 1.11.2，media3 原始错误码
///   透传到卡片日志，真机再失败可直接归因。
/// * Windows/Linux 桌面：`media_kit`（libmpv）。
///
/// Windows 特例：libmpv 默认 `hwdec=auto`（D3D11VA），部分驱动/显卡组合在
/// HEVC 直播流上会出现随机黑帧，摄像头卡固定关闭硬件解码走软解
/// （码率 ~1Mbps，软解开销可忽略），消除随机黑屏。
///
/// 行为对齐 Web：
/// * 编辑态 / 未连接 / 取流失败 / 重试：显示占位与操作；
/// * 进入视口且页面可见且已连接才起播，离开视口/退后台/离开页面即释放；
/// * 底栏：名称 + 静音切换 + 全屏；点击卡片打开放大灯箱（点击任意处或 ESC 收起）。
class CardCamera extends ConsumerStatefulWidget {
  const CardCamera({
    super.key,
    required this.card,
    required this.strings,
    this.editing = false,
    this.preview = false,
    this.zoomable = true,
  });

  final HaosCard card;
  final HaosStrings strings;
  final bool editing;
  final bool preview;
  final bool zoomable;

  @override
  ConsumerState<CardCamera> createState() => _CardCameraState();
}

class _CardCameraState extends ConsumerState<CardCamera>
    with WidgetsBindingObserver {
  static const Color _scrimStrong = Color(0xE6000000);
  static const Color _scrimSoft = Color(0x59000000);

  // 快照占位（对齐 HA 前端 hui-image.ts 10s 定时快照）：冷流未就绪/起流失败时顶上
  Timer? _snapshotTimer;
  String? _snapshotUrl;
  Map<String, String>? _snapshotHeaders;
  int _snapshotBust = 0;
  bool _videoReady = false;

  bool _error = false;
  bool _loading = false;
  bool _muted = true;
  bool _inView = false;
  bool _pageVisible = true;
  bool _appResumed = true;
  bool _starting = false;
  bool _expanded = false;
  bool _dialogOpen = false;
  bool _syncScheduled = false;

  // 取流失败自愈：3/6/12/24/30s 退避 + ±20% 抖动，持续失败保持 30s 慢探活；
  // 不可见 / 编辑态 / HA 断连时不起定时器，成功出画（_markReady）归零。
  int _autoRetries = 0;
  bool _reconnecting = false;
  // 401 立即刷令牌重试仅允许一次；刷新后仍 401 则转入退避，避免 0ms 无限循环。
  bool _authRetryUsed = false;
  Timer? _retryTimer;

  // 桌面端（Windows/Linux）：media_kit（libmpv）
  Player? _mpv;
  VideoController? _videoController;
  StreamSubscription<String>? _mpvErrorSub;
  StreamSubscription<VideoParams>? _mpvParamsSub;
  StreamSubscription<int?>? _mpvWidthSub;
  Timer? _loadTimer;

  // Android：media3(ExoPlayer) 单解码路径（对齐 HA 安卓官方客户端）。
  HaosCameraMedia3Player? _media3;
  int? _media3TextureId;

  double _aspect = 16 / 9;
  ScrollPosition? _scrollPosition;
  int _generation = 0;
  bool _advancedOnce = false;

  String get _entityId {
    final list = widget.card.entities;
    return (list == null || list.isEmpty) ? '' : list.first;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleSync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pageVisible = TickerMode.of(context);
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable?.position != _scrollPosition) {
      _scrollPosition?.removeListener(_scheduleVisibilityCheck);
      _scrollPosition = scrollable?.position;
      _scrollPosition?.addListener(_scheduleVisibilityCheck);
    }
    // 同步结算可见性与播放状态。关键：托盘隐藏后引擎冻结帧调度（全局
    // TickerMode 静音、无 setState → 无帧），一切 addPostFrameCallback 都不会
    // 执行——若只靠 postFrame 回调停流，托盘后台摄像头会持续拉流渲染
    // （GPU/CPU 高占用）。TickerMode 翻转（托盘隐藏/恢复）与路由覆盖都会
    // 走到这里，同步结算可脱离帧调度独立生效。
    final visible = _computeVisibility();
    if (visible != _inView) {
      _inView = visible;
      if (visible) _onBecameVisible();
    }
    _syncPlayback();
    _scheduleVisibilityCheck();
  }

  /// 同步计算本卡片当前是否可见（帧调度无关）。
  bool _computeVisibility() {
    if (!mounted) return false;
    final route = ModalRoute.of(context);
    final routeCurrent = route == null || route.isCurrent;
    if (!routeCurrent || !_pageVisible) return false;
    final box = context.findRenderObject() as RenderBox?;
    final screen = MediaQuery.sizeOf(context);
    return haosCameraVisible(
      routeCurrent: routeCurrent,
      pageVisible: _pageVisible,
      rect: (box == null || !box.hasSize || !box.attached)
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
      screen: screen,
    );
  }

  @override
  void didUpdateWidget(covariant CardCamera oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldFirst = (oldWidget.card.entities ?? const <String>[]).isEmpty
        ? ''
        : oldWidget.card.entities!.first;
    final newFirst = (widget.card.entities ?? const <String>[]).isEmpty
        ? ''
        : widget.card.entities!.first;
    if (oldWidget.editing != widget.editing ||
        oldWidget.card.id != widget.card.id ||
        oldFirst != newFirst) {
      if (widget.editing) _disposeBackend();
      if (widget.editing ||
          oldWidget.card.id != widget.card.id ||
          oldFirst != newFirst) {
        _clearSnapshot();
      }
      _error = false;
      _scheduleSync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 桌面端按「窗口是否可见」分三态处理（托盘关闭走原生 SW_HIDE，
    // Flutter 会发出 hidden；鼠标点其他窗口只触发 inactive，窗口仍可见）：
    // - hidden/paused/detached：窗口不可见 → 停流，避免托盘后台 GPU 空转；
    // - resumed：窗口恢复 → 刷新可见性检查并重连；
    // - inactive：仅失焦仍可见 → 继续拉流（否则一失焦摄像头就黑屏）。
    // 移动端保持原逻辑：离开前台（非 resumed）停流省电，resumed 时重连。
    final desktop =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.linux);
    if (desktop) {
      switch (state) {
        case AppLifecycleState.resumed:
          _appResumed = true;
          _onBecameVisible();
          _scheduleVisibilityCheck();
        case AppLifecycleState.inactive:
          break;
        case AppLifecycleState.hidden:
        case AppLifecycleState.paused:
        case AppLifecycleState.detached:
          _appResumed = false;
          _disposeBackend();
          _clearSnapshot();
      }
      return;
    }
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _appResumed) return;
    _appResumed = resumed;
    if (resumed) {
      _onBecameVisible();
      _scheduleVisibilityCheck();
    } else {
      _disposeBackend();
      _clearSnapshot();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollPosition?.removeListener(_scheduleVisibilityCheck);
    _retryTimer?.cancel();
    _retryTimer = null;
    _disposeBackend();
    _clearSnapshot();
    super.dispose();
  }

  void _scheduleVisibilityCheck() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final visible = _computeVisibility();
      if (visible != _inView) {
        _inView = visible;
        if (visible) _onBecameVisible();
        _scheduleSync();
      }
    });
  }

  /// 回到可见态时若处于失败占位，立即清错重连（不再被 _canPlay 的 !_error 阻断）。
  void _onBecameVisible() {
    if (!mounted ||
        !_error ||
        !_connected ||
        widget.editing ||
        widget.preview) {
      return;
    }
    _retryTimer?.cancel();
    _retryTimer = null;
    _autoRetries = 0;
    _authRetryUsed = false;
    _reconnecting = false;
    _error = false;
    _scheduleSync();
  }

  void _scheduleSync() {
    if (_syncScheduled || !mounted) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (mounted) _syncPlayback();
    });
  }

  bool get _connected => ref.read(haosControllerProvider).status.connected;

  // 有快照时即使实时流起流失败也继续显示 stage（失败也顶着）
  bool get _showVideo =>
      !widget.editing && _connected && (!_error || _snapshotUrl != null);

  bool get _canPlay =>
      _entityId.isNotEmpty &&
      !widget.editing &&
      _inView &&
      _pageVisible &&
      _appResumed &&
      !widget.preview &&
      _connected &&
      !_error;

  bool get _canZoom => widget.zoomable && !widget.editing && _showVideo;

  bool get _hasBackend => _mpv != null || _media3 != null;

  /// Android 走 media3（ExoPlayer，对齐 HA 官方客户端）；桌面保持 libmpv。
  bool get _useMedia3 =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void _syncPlayback() {
    if (!mounted) return;
    if (_canPlay) {
      if (!_hasBackend && !_starting && !_error) {
        unawaited(_start());
      }
    } else {
      // 仅因 _error 导致不可播放时保留重连定时器；进入编辑/不可见/断连才取消。
      if (widget.editing ||
          widget.preview ||
          !_inView ||
          !_pageVisible ||
          !_appResumed ||
          !_connected ||
          _entityId.isEmpty) {
        _retryTimer?.cancel();
        _retryTimer = null;
        _clearSnapshot();
      }
      if (_hasBackend) {
        _disposeBackend();
        if (mounted) {
          setState(() {
            _loading = false;
          });
        }
      }
    }
  }

  void _disposeBackend() {
    _generation += 1;
    _starting = false;
    _loadTimer?.cancel();
    _loadTimer = null;
    _mpvErrorSub?.cancel();
    _mpvErrorSub = null;
    _mpvParamsSub?.cancel();
    _mpvParamsSub = null;
    _mpvWidthSub?.cancel();
    _mpvWidthSub = null;
    final mpv = _mpv;
    _mpv = null;
    _videoController = null;
    if (mpv != null) {
      Logger.infoWithTag('haos.camera', 'backend disposed: $_entityId');
      unawaited(mpv.dispose());
    }
    final media3 = _media3;
    _media3 = null;
    _media3TextureId = null;
    if (media3 != null) {
      media3.onFirstFrame = null;
      media3.onVideoSize = null;
      media3.onError = null;
      Logger.infoWithTag('haos.camera', 'media3 disposed: $_entityId');
      unawaited(media3.dispose());
    }
    _advancedOnce = false;
  }

  void _stopSnapshotPoll() {
    _snapshotTimer?.cancel();
    _snapshotTimer = null;
  }

  void _clearSnapshot() {
    _stopSnapshotPoll();
    _snapshotUrl = null;
    _snapshotHeaders = null;
    _snapshotBust = 0;
    _videoReady = false;
  }

  bool _canPollSnapshot() =>
      _entityId.isNotEmpty &&
      haosCameraSnapshotPollNeeded(
        videoReady: _videoReady,
        visible: _inView && _pageVisible && _appResumed,
        connected: _connected,
        editing: widget.editing,
        preview: widget.preview,
      );

  Future<void> _refreshSnapshot({bool refreshToken = false}) async {
    if (!mounted || !_canPollSnapshot()) {
      _stopSnapshotPoll();
      return;
    }
    final gen = _generation;
    final entityId = _entityId;
    try {
      final snap = await ref
          .read(haosControllerProvider.notifier)
          .buildCameraSnapshot(
            entityId,
            bust: ++_snapshotBust,
            refreshToken: refreshToken,
          );
      if (!mounted || gen != _generation || !_canPollSnapshot()) return;
      if (snap == null || snap.url.isEmpty) return;
      setState(() {
        _snapshotUrl = snap.url;
        _snapshotHeaders = snap.headers;
      });
    } catch (_) {
      // 快照失败不打断主播放链路，下一轮 10s 再试
    }
  }

  void _startSnapshotPoll({bool refreshToken = false}) {
    _stopSnapshotPoll();
    if (!_canPollSnapshot()) return;
    unawaited(_refreshSnapshot(refreshToken: refreshToken));
    _snapshotTimer = Timer.periodic(
      const Duration(milliseconds: haosCameraSnapshotIntervalMs),
      (_) => unawaited(_refreshSnapshot()),
    );
  }

  Future<void> _start({bool refreshToken = false}) async {
    _disposeBackend();
    _videoReady = false;
    _startSnapshotPoll(refreshToken: refreshToken);
    if (!_canPlay || !mounted) return;
    final gen = _generation;
    _starting = true;
    _advancedOnce = false;
    setState(() {
      _loading = true;
      _error = false;
    });
    HaosCameraStream? stream;
    try {
      final ctl = ref.read(haosControllerProvider.notifier);
      stream = refreshToken
          ? await ctl.refreshCameraStream(_entityId)
          : await ctl.buildCameraStream(_entityId);
    } catch (_) {
      stream = null;
    }
    if (!mounted || gen != _generation || !_canPlay) {
      if (mounted && gen == _generation) {
        _starting = false;
        setState(() => _loading = false);
      }
      return;
    }
    if (stream == null || stream.url.isEmpty) {
      _starting = false;
      setState(() {
        _loading = false;
        _error = true;
      });
      Logger.warnWithTag(
        'haos.camera',
        'camera stream unavailable for $_entityId (token/base), retry #$_autoRetries',
      );
      _scheduleAutoRetry();
      return;
    }
    // 超时兜底：超过 20s 仍无首帧/宽高事件则判失败，转入退避重连。
    _loadTimer?.cancel();
    _loadTimer = Timer(const Duration(seconds: 20), () {
      if (!mounted || gen != _generation) return;
      if (_loading) {
        _fail('timeout: no first frame in 20s');
      }
    });
    if (_useMedia3) {
      await _startMedia3(stream, gen);
    } else {
      await _startMediaKit(stream, gen);
    }
    if (mounted && gen == _generation) {
      _starting = false;
    }
  }

  /// Android：media3(ExoPlayer) 起播（原生 create+play 合一，见 HaosCameraEngine）。
  Future<void> _startMedia3(HaosCameraStream stream, int gen) async {
    HaosCameraMedia3Player player;
    try {
      player = await HaosCameraMedia3Player.create(
        url: stream.url,
        headers: stream.headers,
        muted: _muted,
      );
    } catch (e) {
      if (mounted && gen == _generation) _fail('media3 create: $e');
      return;
    }
    if (!mounted || gen != _generation) {
      unawaited(player.dispose());
      return;
    }
    _media3 = player;
    _media3TextureId = player.textureId;
    player.onFirstFrame = () {
      if (!mounted || gen != _generation || _media3 != player) return;
      _markReady(null);
    };
    player.onVideoSize = (int width, int height) {
      if (!mounted || gen != _generation || _media3 != player) return;
      if (width > 0 && height > 0) {
        final a = width / height;
        if ((a - _aspect).abs() > 0.001) {
          setState(() => _aspect = a);
        }
      }
    };
    player.onError = (int code, String message) {
      if (!mounted || gen != _generation || _media3 != player) return;
      // media3 原始错误码透传：真机黑屏根因未定位，靠它直接归因。
      _fail('media3 error#$code: $message');
    };
  }

  Future<void> _startMediaKit(HaosCameraStream stream, int gen) async {
    final Player player;
    final VideoController controller;
    try {
      player = Player();
      // Windows：HEVC 直播流上部分驱动/显卡组合的硬解（D3D11VA）会出现随机
      // 黑帧，摄像头卡固定走软解（码率 ~1Mbps，软解开销可忽略）。本分支仅在
      // 桌面端触达（Android 已分流到 media3）。
      controller = VideoController(
        player,
        configuration: VideoControllerConfiguration(
          enableHardwareAcceleration:
              defaultTargetPlatform != TargetPlatform.windows,
        ),
      );
    } catch (e) {
      if (mounted && gen == _generation) _fail('player init: $e');
      return;
    }
    _mpv = player;
    _videoController = controller;
    _mpvErrorSub = player.stream.error.listen((msg) {
      if (!mounted || gen != _generation || _mpv != player) return;
      if (msg.trim().isEmpty) return;
      _fail(msg);
    });
    _mpvParamsSub = player.stream.videoParams.listen((params) {
      if (!mounted || gen != _generation) return;
      final a = _aspectFromParams(params);
      if (a != null && (a - _aspect).abs() > 0.001) {
        setState(() => _aspect = a);
      }
    });
    _mpvWidthSub = player.stream.width.listen((w) {
      if (!mounted || gen != _generation || _mpv != player) return;
      if (w != null && w > 0) _markReady(null);
    });
    try {
      await player.open(Media(stream.url, httpHeaders: stream.headers));
    } catch (e) {
      if (mounted && gen == _generation && _mpv == player) _fail('open: $e');
      return;
    }
    if (!mounted || gen != _generation || _mpv != player) return;
    try {
      await player.setVolume(_muted ? 0.0 : 100.0);
    } catch (_) {}
  }

  double? _aspectFromParams(VideoParams p) {
    final aspect = p.aspect;
    if (aspect != null && aspect > 0) return aspect;
    final w = p.dw ?? p.w;
    final h = p.dh ?? p.h;
    if (w != null && h != null && w > 0 && h > 0) return w / h;
    return null;
  }

  void _markReady(double? aspect) {
    if (_advancedOnce) return;
    _advancedOnce = true;
    _videoReady = true;
    _stopSnapshotPoll();
    _loadTimer?.cancel();
    _loadTimer = null;
    // 成功出画：自动重试计数归零，取消挂起的重试。
    _autoRetries = 0;
    _authRetryUsed = false;
    _reconnecting = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (aspect != null && aspect.isFinite && aspect > 0) {
        _aspect = aspect;
      }
    });
  }

  void _fail([String? reason]) {
    if (!mounted) return;
    _disposeBackend();
    setState(() {
      _loading = false;
      _error = true;
    });
    final authExpired =
        reason != null &&
        RegExp(
          r'\b401\b|unauthorized|authentication failed',
          caseSensitive: false,
        ).hasMatch(reason);
    Logger.warnWithTag(
      'haos.camera',
      'camera $_entityId playback failed${reason == null ? '' : ': $reason'}, '
          'retry #$_autoRetries${authExpired ? ' (auth refresh)' : ''}',
    );
    // 起流失败也继续每 10s 刷新快照顶着画面（与 Web 端一致）
    _startSnapshotPoll();
    _scheduleAutoRetry(immediate: authExpired);
  }

  /// 连接失败自愈：3/6/12/24/30s 指数退避 + ±20% 抖动，持续失败保持 30s 慢探活；
  /// 不可见 / 编辑态 / HA 断连时不起定时器，成功出画（_markReady）归零。
  /// 401 鉴权失效走 [immediate] 立即刷令牌重试，不占退避预算。
  void _scheduleAutoRetry({bool immediate = false}) {
    if (!mounted || widget.editing || widget.preview || _entityId.isEmpty) {
      return;
    }
    if (!_connected || !_inView || !_pageVisible || !_appResumed) return;
    if (immediate) {
      if (!haosCameraAuthRetryImmediate(immediate, _authRetryUsed)) {
        // 刷新令牌后仍 401：转入退避，避免 0ms 无限循环打爆后端。
        _scheduleAutoRetry();
        return;
      }
      _authRetryUsed = true;
      Logger.warnWithTag(
        'haos.camera',
        'auth expired, refresh token for $_entityId',
      );
      _autoRetries = 0;
      _retryTimer?.cancel();
      _retryTimer = null;
      setState(() {
        _error = false;
        _reconnecting = true;
      });
      unawaited(_start(refreshToken: true));
      return;
    }
    final delay = Duration(
      milliseconds: haosCameraRetryDelayMs(
        _autoRetries,
        jitter: (Random().nextDouble() - 0.5) * 0.4,
      ),
    );
    _autoRetries += 1;
    setState(() => _reconnecting = true);
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (!mounted || widget.editing || widget.preview || !_error) return;
      if (!_connected || !_inView || !_pageVisible || !_appResumed) return;
      _error = false;
      unawaited(_start(refreshToken: true));
    });
  }

  Future<void> _toggleMute() async {
    final next = !_muted;
    setState(() => _muted = next);
    final mpv = _mpv;
    if (mpv != null) {
      try {
        await mpv.setVolume(next ? 0.0 : 100.0);
      } catch (_) {}
    }
    final media3 = _media3;
    if (media3 != null) {
      try {
        await media3.setMuted(next);
      } catch (_) {}
    }
  }

  void _retry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _autoRetries = 0;
    _authRetryUsed = false;
    _reconnecting = false;
    _error = false;
    _videoReady = false;
    _startSnapshotPoll();
    if (mounted) {
      setState(() {
        _loading = true;
      });
    }
    unawaited(_start(refreshToken: true));
  }

  Future<void> _openExpanded() async {
    if (!_canZoom || _dialogOpen || _expanded) return;
    _dialogOpen = true;
    setState(() => _expanded = true);
    final s = widget.strings;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: s.t('haos.camera.fullscreen'),
      barrierColor: Colors.black.withValues(alpha: 0.9),
      transitionDuration: const Duration(milliseconds: 140),
      pageBuilder: (dialogContext, _, _) {
        final size = MediaQuery.sizeOf(dialogContext);
        final aspect = _aspect > 0 && _aspect.isFinite ? _aspect : 16 / 9;
        var w = size.width * 0.92;
        var h = w / aspect;
        if (h > size.height * 0.86) {
          h = size.height * 0.86;
          w = h * aspect;
        }
        return CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(dialogContext).maybePop(),
          },
          child: Focus(
            autofocus: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(dialogContext).maybePop(),
              child: Center(
                child: SizedBox(
                  width: w,
                  height: h,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: _buildStage(s, expanded: true),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondary, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    );
    _dialogOpen = false;
    if (mounted) setState(() => _expanded = false);
  }

  @override
  Widget build(BuildContext context) {
    // 监听状态变化（连接状态、实体名称等），但播放起停只依赖派生条件。
    final state = ref.watch(haosControllerProvider);
    final s = widget.strings;
    final colors = context.musicFlowColors;
    ref.listen<HaosState>(haosControllerProvider, (prev, next) {
      if (prev?.status.connected != next.status.connected ||
          prev?.disabled != next.disabled) {
        if (!next.status.connected) {
          _disposeBackend();
          _clearSnapshot();
          // 断连期间不做自动重试，挂起的重试直接取消。
          _retryTimer?.cancel();
          _retryTimer = null;
          _reconnecting = false;
        } else if (prev != null && _error) {
          // HA 重连成功后自动清错重试（瞬态取流失败随重连自愈）。
          _error = false;
          _autoRetries = 0;
          _authRetryUsed = false;
          _reconnecting = false;
          Logger.infoWithTag(
            'haos.camera',
            'ha reconnected, auto retry camera $_entityId',
          );
        }
        _scheduleSync();
      }
    });
    _scheduleSync();

    if (widget.editing) {
      return Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 120),
        decoration: BoxDecoration(
          color: colors.raised,
          borderRadius: context.musicFlowRadii.surface,
          border: Border.all(color: colors.divider),
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            HaosIcon('mdi:video', size: 36, color: colors.muted),
            const SizedBox(height: 8),
            Text(
              s.t('haos.camera.editPlaceholder'),
              textAlign: TextAlign.center,
              style: context.musicFlowTypography.metadata.copyWith(
                color: colors.muted,
                fontSize: 12,
              ),
            ),
          ],
        ),
      );
    }

    final connected = state.status.connected;
    final showVideo =
        !widget.editing && connected && (!_error || _snapshotUrl != null);
    final canZoom = widget.zoomable && !widget.editing && showVideo;

    Widget child;
    if (showVideo) {
      child = ClipRRect(
        borderRadius: context.musicFlowRadii.surface,
        child: _buildStage(s),
      );
      if (canZoom) {
        child = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _openExpanded,
          child: MouseRegion(cursor: SystemMouseCursors.zoomIn, child: child),
        );
      }
    } else {
      child = _buildPlaceholder(s, connected, colors);
    }

    if (widget.preview) {
      child = AbsorbPointer(child: child);
    }
    return SizedBox.expand(child: child);
  }

  Widget _buildPlaceholder(
    HaosStrings s,
    bool connected,
    MusicFlowColors colors,
  ) {
    final retryEnabled = connected && _entityId.isNotEmpty;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 120),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: context.musicFlowRadii.surface,
        border: Border.all(color: colors.divider),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          HaosIcon(
            connected ? 'mdi:video-off' : 'mdi:lan-disconnect',
            size: 34,
            color: colors.muted,
          ),
          const SizedBox(height: 8),
          Text(
            connected
                ? (_reconnecting
                      ? s.t('haos.camera.reconnecting')
                      : s.t('haos.camera.unsupported'))
                : s.t('haos.control.notConnected'),
            textAlign: TextAlign.center,
            style: context.musicFlowTypography.metadata.copyWith(
              color: colors.muted,
              fontSize: 12,
            ),
          ),
          if (connected) ...<Widget>[
            const SizedBox(height: 8),
            HaosChipButton(
              label: s.t('haos.camera.retry'),
              dense: true,
              onPressed: retryEnabled ? _retry : null,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDisplayName(HaosState state) {
    final card = widget.card;
    final title = (card.title ?? '').trim();
    if (title.isNotEmpty) {
      return Text(title, maxLines: 1, overflow: TextOverflow.ellipsis);
    }
    final id = _entityId;
    final entity = id.isEmpty ? null : state.entities[id];
    // 实体名缺失且快照未到 → 占位，不用实体 ID 冒充名称。
    if (entity == null) {
      return _ellipsisText(state.entitiesLive ? id : '…');
    }
    final rowOverride = card.rows?[id];
    final override = state.dashboard.entityOverrides[id];
    final name = resolveEntityName(
      entity,
      row: rowOverride,
      entityOverride: override,
    );
    return _ellipsisText(name.isEmpty ? id : name);
  }

  Widget _ellipsisText(String text) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: Colors.white,
        height: 1.2,
      ),
    );
  }

  Widget _buildStage(HaosStrings s, {bool expanded = false}) {
    final state = ref.read(haosControllerProvider);
    final controller = _videoController;
    final media3TextureId = _media3TextureId;
    final Widget video;
    if (_useMedia3) {
      // Flutter Texture 按纹理实际尺寸铺满，用 AspectRatio 模拟 libmpv 的
      // contain 适配（黑底等比、不裁切、不拉伸）。
      video = media3TextureId == null
          ? const ColoredBox(color: _scrimStrong)
          : Center(
              child: AspectRatio(
                aspectRatio: _aspect > 0 && _aspect.isFinite ? _aspect : 16 / 9,
                child: Texture(textureId: media3TextureId),
              ),
            );
    } else {
      video = controller == null
          ? const ColoredBox(color: _scrimStrong)
          : Video(
              controller: controller,
              controls: NoVideoControls,
              fit: BoxFit.contain,
              fill: _scrimStrong,
              wakelock: false,
              pauseUponEnteringBackgroundMode: false,
              resumeUponEnteringForegroundMode: false,
            );
    }

    return ColoredBox(
      color: _scrimStrong,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Positioned.fill(child: video),
          // 快照占位：对齐 HA hui-image.ts 10s 定时快照；实时流首帧到达后淡出。
          if (_snapshotUrl != null)
            Positioned.fill(
              child: AnimatedOpacity(
                opacity: _videoReady ? 0.0 : 1.0,
                duration: const Duration(milliseconds: 350),
                child: IgnorePointer(
                  child: Image.network(
                    _snapshotUrl!,
                    headers: _snapshotHeaders,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    errorBuilder: (_, e, s) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          // 左上角连接状态角标：未出画（等待连接/断线重连中）显示「连接中」+转圈动画，
          // 实时流首帧出画后变为绿色实心圆点+「实时」。卡片/全屏灯箱/编辑预览三处
          // 共用本 stage 即同时覆盖；错误态点击角标可立即重试。
          Positioned(
            top: 8,
            left: 8,
            child: GestureDetector(
              onTap: _error ? _retry : null,
              child: HaosCameraLiveBadge(
                live: _videoReady && !_error,
                strings: s,
              ),
            ),
          ),
          // 底栏：名称 + 静音 / 全屏（不随父级点击放大）。
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                color: Colors.black.withValues(alpha: 0.55),
                child: Row(
                  children: <Widget>[
                    Expanded(child: _buildDisplayName(state)),
                    const SizedBox(width: 8),
                    _CameraBarButton(
                      icon: _muted ? 'mdi:volume-off' : 'mdi:volume-high',
                      label: _muted
                          ? s.t('haos.camera.unmute')
                          : s.t('haos.camera.mute'),
                      onPressed: _toggleMute,
                    ),
                    if (!expanded) ...<Widget>[
                      const SizedBox(width: 4),
                      _CameraBarButton(
                        icon: 'mdi:fullscreen',
                        label: s.t('haos.camera.fullscreen'),
                        onPressed: _openExpanded,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (_loading && _snapshotUrl == null)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: _scrimSoft,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        s.t('haos.camera.loading'),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 摄像头画面左上角的连接状态角标：
/// - 未出画（等待连接 / 断线重连）：转圈动画 + 「连接中」，让用户知道画面不是实时；
/// - 实时流首帧出画：绿色实心圆点 + 「实时」。
class HaosCameraLiveBadge extends StatelessWidget {
  const HaosCameraLiveBadge({
    super.key,
    required this.live,
    required this.strings,
  });

  final bool live;
  final HaosStrings strings;

  /// 实时状态指示点颜色（绿）。
  static const Color liveDotColor = Color(0xFF34C759);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (live)
            Container(
              key: const Key('haos-camera-live-dot'),
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                color: liveDotColor,
                shape: BoxShape.circle,
              ),
            )
          else
            const SizedBox(
              key: Key('haos-camera-connecting-spinner'),
              width: 10,
              height: 10,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: Colors.white,
              ),
            ),
          const SizedBox(width: 6),
          Text(
            live
                ? strings.t('haos.camera.live')
                : strings.t('haos.camera.connecting'),
            style: const TextStyle(
              fontSize: 11,
              color: Colors.white,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

class _CameraBarButton extends StatelessWidget {
  const _CameraBarButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final String icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(999);
    return MusicFlowPressable(
      onPressed: onPressed,
      borderRadius: radius,
      minimumSize: const Size(26, 26),
      semanticLabel: label,
      // 深色媒体底栏上的按钮：用白色前景叠色，主题 accent 在暗底上不明显。
      hoverOverlayColor: Colors.white,
      child: Tooltip(
        message: label,
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.14),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
          ),
          child: HaosIcon(icon, size: 14, color: Colors.white),
        ),
      ),
    );
  }
}
