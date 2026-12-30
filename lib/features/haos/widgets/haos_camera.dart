import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:video_player/video_player.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/haos_strings.dart';
import '../logic/icon_map.dart';
import '../models/haos_models.dart';
import '../state/haos_controller.dart';
import 'haos_icon.dart';
import 'haos_ui.dart';

/// 摄像头卡片（实时流观看）：镜像 Web 端 CardCamera.vue。
///
/// 取流：HLS 代理 `/rest/api/v1/haos/camera/<id>/hls/master.m3u8`，请求需带
/// `Authorization: Bearer <jwt>`（见 [HaosController.buildCameraStream]）。
///
/// 播放后端按平台分流：
/// * Android：`video_player`（ExoPlayer，原生 HLS + 自定义请求头，不额外引入 libmpv）；
/// * Windows / Linux 桌面：`media_kit` + `media_kit_video`（libmpv，支持 `httpHeaders`）。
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
  final bool _isAndroid =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  // 桌面：media_kit
  Player? _mpv;
  VideoController? _videoController;
  StreamSubscription<String>? _mpvErrorSub;
  StreamSubscription<VideoParams>? _mpvParamsSub;
  StreamSubscription<int?>? _mpvWidthSub;
  Timer? _loadTimer;

  // Android：video_player
  VideoPlayerController? _vp;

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
    _scheduleVisibilityCheck();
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
      _error = false;
      _scheduleSync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _appResumed) return;
    _appResumed = resumed;
    if (resumed) {
      _scheduleVisibilityCheck();
    } else {
      _disposeBackend();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollPosition?.removeListener(_scheduleVisibilityCheck);
    _disposeBackend();
    super.dispose();
  }

  void _scheduleVisibilityCheck() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) return;
      final offset = box.localToGlobal(Offset.zero);
      final screen = MediaQuery.sizeOf(context);
      if (screen.isEmpty) return;
      final rect = offset & box.size;
      final visible =
          rect.bottom > 0 &&
          rect.top < screen.height &&
          rect.right > 0 &&
          rect.left < screen.width;
      if (visible != _inView) {
        _inView = visible;
        _scheduleSync();
      }
    });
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

  bool get _showVideo =>
      !widget.editing && _connected && !_error;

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

  bool get _hasBackend => _mpv != null || _vp != null;

  void _syncPlayback() {
    if (!mounted) return;
    if (_canPlay) {
      if (!_hasBackend && !_starting && !_error) {
        unawaited(_start());
      }
    } else if (_hasBackend) {
      _disposeBackend();
      if (mounted) {
        setState(() {
          _loading = false;
        });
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
      unawaited(mpv.dispose());
    }
    final vp = _vp;
    _vp = null;
    if (vp != null) {
      try {
        vp.removeListener(_onVpChanged);
      } catch (_) {}
      unawaited(vp.dispose());
    }
    _advancedOnce = false;
  }

  Future<void> _start({bool refreshToken = false}) async {
    _disposeBackend();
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
      return;
    }
    // 超时兜底：超过 15s 仍无首帧/宽高事件则判失败，允许用户重试。
    _loadTimer?.cancel();
    _loadTimer = Timer(const Duration(seconds: 15), () {
      if (!mounted || gen != _generation) return;
      if (_loading) {
        _fail();
      }
    });
    if (_isAndroid) {
      await _startVideoPlayer(stream, gen);
    } else {
      await _startMediaKit(stream, gen);
    }
    if (mounted && gen == _generation) {
      _starting = false;
    }
  }

  Future<void> _startVideoPlayer(HaosCameraStream stream, int gen) async {
    final ctrl = VideoPlayerController.networkUrl(
      Uri.parse(stream.url),
      httpHeaders: stream.headers,
    );
    _vp = ctrl;
    ctrl.addListener(_onVpChanged);
    try {
      await ctrl.initialize();
    } catch (_) {
      if (mounted && gen == _generation && _vp == ctrl) _fail();
      return;
    }
    if (!mounted || gen != _generation || _vp != ctrl) return;
    try {
      await ctrl.setLooping(true);
      await ctrl.setVolume(_muted ? 0 : 1);
      await ctrl.play();
    } catch (_) {
      if (mounted && gen == _generation && _vp == ctrl) _fail();
      return;
    }
    if (!mounted || gen != _generation || _vp != ctrl) return;
    _markReady(ctrl.value.aspectRatio);
  }

  void _onVpChanged() {
    final vp = _vp;
    if (!mounted || vp == null) return;
    final value = vp.value;
    if (value.hasError) {
      _fail();
      return;
    }
    if (value.isInitialized && !_advancedOnce) {
      _markReady(value.aspectRatio);
    }
  }

  Future<void> _startMediaKit(HaosCameraStream stream, int gen) async {
    final Player player;
    final VideoController controller;
    try {
      player = Player();
      controller = VideoController(player);
    } catch (_) {
      if (mounted && gen == _generation) _fail();
      return;
    }
    _mpv = player;
    _videoController = controller;
    _mpvErrorSub = player.stream.error.listen((msg) {
      if (!mounted || gen != _generation || _mpv != player) return;
      if (msg.trim().isEmpty) return;
      _fail();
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
    } catch (_) {
      if (mounted && gen == _generation && _mpv == player) _fail();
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
    _loadTimer?.cancel();
    _loadTimer = null;
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (aspect != null && aspect.isFinite && aspect > 0) {
        _aspect = aspect;
      }
    });
  }

  void _fail() {
    if (!mounted) return;
    _disposeBackend();
    setState(() {
      _loading = false;
      _error = true;
    });
  }

  Future<void> _toggleMute() async {
    final next = !_muted;
    setState(() => _muted = next);
    final vp = _vp;
    if (vp != null) {
      try {
        await vp.setVolume(next ? 0 : 1);
      } catch (_) {}
    }
    final mpv = _mpv;
    if (mpv != null) {
      try {
        await mpv.setVolume(next ? 0.0 : 100.0);
      } catch (_) {}
    }
  }

  void _retry() {
    _error = false;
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
        if (!next.status.connected) _disposeBackend();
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
    final showVideo = !widget.editing && connected && !_error;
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
          child: MouseRegion(
            cursor: SystemMouseCursors.zoomIn,
            child: child,
          ),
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
                ? s.t('haos.camera.unsupported')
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
    if (title.isNotEmpty) return Text(title, maxLines: 1, overflow: TextOverflow.ellipsis);
    final id = _entityId;
    final entity = id.isEmpty ? null : state.entities[id];
    if (entity == null) return _ellipsisText(id);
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
    Widget video;
    if (_isAndroid) {
      final vp = _vp;
      if (vp == null || !vp.value.isInitialized) {
        video = const ColoredBox(color: _scrimStrong);
      } else {
        video = FittedBox(
          fit: BoxFit.contain,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: vp.value.size.width > 0 ? vp.value.size.width : 16,
            height: vp.value.size.height > 0 ? vp.value.size.height : 9,
            child: VideoPlayer(vp),
          ),
        );
      }
    } else {
      final controller = _videoController;
      if (controller == null) {
        video = const ColoredBox(color: _scrimStrong);
      } else {
        video = Video(
          controller: controller,
          controls: NoVideoControls,
          fit: BoxFit.contain,
          fill: _scrimStrong,
          wakelock: false,
          pauseUponEnteringBackgroundMode: false,
          resumeUponEnteringForegroundMode: false,
        );
      }
    }

    return ColoredBox(
      color: _scrimStrong,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Positioned.fill(child: video),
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
          if (_loading)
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
      child: Tooltip(
        message: label,
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.14),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.24),
            ),
          ),
          child: HaosIcon(icon, size: 14, color: Colors.white),
        ),
      ),
    );
  }
}
