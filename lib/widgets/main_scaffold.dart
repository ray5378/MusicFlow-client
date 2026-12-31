import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:musicflow_client/core/design/components/music_flow_anchor.dart';
import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/network/connectivity_monitor.dart';
import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/data/models/server_address.dart';
import 'package:musicflow_client/features/haos/pages/haos_page.dart';
import 'package:musicflow_client/features/haos/widgets/haos_brand_icon.dart';
import 'package:musicflow_client/features/library/pages/album_list_page.dart';
import 'package:musicflow_client/features/library/pages/artist_list_page.dart';
import 'package:musicflow_client/features/library/pages/playlist_search_page.dart';
import 'package:musicflow_client/features/library/pages/song_list_page.dart';
import 'package:musicflow_client/features/library/pages/starred_page.dart';
import 'package:musicflow_client/features/library/pages/style_page.dart';
 import 'package:musicflow_client/features/settings/pages/offline_cached_songs_page.dart';
import 'package:musicflow_client/features/study/pages/study_home_page.dart';
import 'package:musicflow_client/features/player/widgets/mini_player.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/api/api_provider.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/player/effective_volume.dart';
import 'package:musicflow_client/providers/ui/haos_entry_provider.dart';
import 'package:musicflow_client/providers/ui/home_section_layout_provider.dart';
import 'package:musicflow_client/providers/ui/nav_order_provider.dart';
import 'package:musicflow_client/providers/ui/navigation_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/providers/library/random_songs_push_provider.dart';
import 'package:musicflow_client/providers/media/notification_lyrics_provider.dart';
import 'package:musicflow_client/providers/media/status_lyrics_provider.dart';
import 'package:musicflow_client/widgets/app_drawer.dart';
import 'package:musicflow_client/widgets/music_flow_app_shell/connection_beacon.dart';
import 'package:musicflow_client/widgets/music_flow_app_shell/music_flow_app_shell.dart';
import 'package:musicflow_client/widgets/music_flow_app_shell/music_flow_network_status_bar.dart';
import 'package:musicflow_client/widgets/music_flow_app_shell/music_flow_shell_navigation.dart';
import 'package:musicflow_client/widgets/windows_title_bar.dart';

// GlobalKey used to access Scaffold state (e.g. opening drawer).
final scaffoldKey = GlobalKey<ScaffoldState>();
FocusNode? _appDrawerTriggerFocus;

/// Opens the application drawer while retaining the keyboard focus origin.
///
/// Compact pages and the wide shell share this entry point so a drawer-owned
/// overlay can return focus to the exact menu control that launched it.
void openMusicFlowAppDrawer() {
  final currentFocus = FocusManager.instance.primaryFocus;
  if (currentFocus != null &&
      currentFocus.context != null &&
      currentFocus.canRequestFocus) {
    _appDrawerTriggerFocus = currentFocus;
  }
  scaffoldKey.currentState?.openDrawer();
}

/// Page headers own the drawer trigger only in the compact shell.
///
/// Medium and expanded layouts expose the same action from their persistent
/// navigation surface, so retaining the page-level button would create a
/// duplicate control and a confusing accessibility traversal order.
bool shouldShowPageDrawerTrigger(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  return context.musicFlowBreakpoints.navigationClass(width) ==
      MusicFlowWindowClass.compact;
}

void _restoreMusicFlowAppDrawerFocus() {
  final triggerFocus = _appDrawerTriggerFocus;
  _appDrawerTriggerFocus = null;
  if (triggerFocus == null ||
      triggerFocus.context == null ||
      !triggerFocus.canRequestFocus) {
    return;
  }
  triggerFocus.requestFocus();
}

enum MusicFlowBackAction {
  closeDrawer,
  popRootNavigator,
  popBranchNavigator,
  switchToDiscover,
  moveAppToBackground,
}

@visibleForTesting
MusicFlowBackAction resolveMusicFlowBackAction({
  required bool drawerOpen,
  required bool rootCanPop,
  required bool branchCanPop,
  required int currentBranchIndex,
}) {
  if (drawerOpen) return MusicFlowBackAction.closeDrawer;
  if (rootCanPop) return MusicFlowBackAction.popRootNavigator;
  if (branchCanPop) return MusicFlowBackAction.popBranchNavigator;
  if (currentBranchIndex != discoverBranchIndex) {
    return MusicFlowBackAction.switchToDiscover;
  }
  return MusicFlowBackAction.moveAppToBackground;
}

/// Windows 桌面端侧栏入口文案为「主页」,其余平台沿用「音乐流」。
/// 命令时的实际文案由调用方在 build 期用 l10n 值注入。
@visibleForTesting
List<MusicFlowShellDestination> musicFlowMainDestinations({required String label}) {
  return <MusicFlowShellDestination>[
    MusicFlowShellDestination(
      branchIndex: discoverBranchIndex,
      label: label,
      icon: AppIcons.home,
      selectedIcon: AppIcons.homeFilled,
    ),
  ];
}

class MainScaffold extends ConsumerStatefulWidget {
  final StatefulNavigationShell navigationShell;
  final List<GlobalKey<NavigatorState>> branchNavigatorKeys;

  const MainScaffold({
    super.key,
    required this.navigationShell,
    required this.branchNavigatorKeys,
    this.drawerOverride,
    this.miniPlayerOverride,
    this.showMiniPlayerOverride,
    this.networkStatusOverride,
  });

  @visibleForTesting
  final Widget? drawerOverride;

  @visibleForTesting
  final Widget? miniPlayerOverride;

  @visibleForTesting
  final bool? showMiniPlayerOverride;

  @visibleForTesting
  final MusicFlowNetworkStatus? networkStatusOverride;

  @override
  ConsumerState<MainScaffold> createState() => _MainScaffoldState();
}

class _MainScaffoldState extends ConsumerState<MainScaffold> {
  static const _logTag = 'BACK';
  static const MethodChannel _appLifecycleChannel = MethodChannel(
    'com.musicflow.app/app_lifecycle',
  );
  static const BasicMessageChannel<String> _trayChannel =
      BasicMessageChannel<String>('com.musicflow.app/tray', StringCodec());
  int? _lastSyncedBranchIndex;

  /// 内容区通过侧栏入口 push 的页面 navId 栈（LIFO，pop 时逐层回退）。
  /// 侧栏高亮跟随栈顶：HAOS/曲库页打开时高亮对应入口，pop 后恢复分支高亮。
  final List<String> _contentNavStack = <String>[];
  StreamSubscription<NetworkType>? _networkTypeSubscription;
  Timer? _initialNetworkStateTimer;
  NetworkType? _observedNetworkType;

  /// 桌面歌词音量滑条回传的节流下发器(首次收到 volume: 消息时创建)。
  ThrottledVolumeSender? _lyricVolumeSender;

  @override
  void initState() {
    super.initState();
    _scheduleVisibleBranchSync();
    if (widget.networkStatusOverride == null) {
      _startNetworkObservation();
    }
    _initTrayListener();
    // 激活 Windows 桌面歌词控制器(启动时恢复开关状态并监听歌词)。
    ref.read(statusLyricsControllerProvider);
    // 激活 Android 通知栏实时歌词控制器(仅移动平台真正监听,桌面为 no-op)。
    ref.read(notificationLyricsControllerProvider);
    // 激活随机歌曲歌单「服务端推送」客户端:连接主项目 WebSocket,收到
    // random-songs-changed 信号时通知客户端按需重拉,替代客户端轮询。
    ref.read(randomSongsPushProvider);
  }

  void _initTrayListener() {
    _trayChannel.setMessageHandler((message) async {
      if (!mounted || message == null) return '';
      // 桌面歌词浮窗音量滑条:volume:<0..1>,按当前链路路由(直投→SOAP 设备/
      // 投屏→POST 后端/本机→just_audio),与迷你播放条音量按钮同一套逻辑;
      // 原生层拖动消息很密,经 ThrottledVolumeSender 节流 + 尾部补发保证
      // 最终值到达(本机 setVolume 自带 1s 落盘防抖,拖动期间不会刷盘)。
      if (message.startsWith('volume:')) {
        final v = double.tryParse(message.substring(7));
        if (v != null) {
          _lyricVolumeSender ??= ThrottledVolumeSender(
            onSend: (val) => setEffectiveVolume(ref, val),
          );
          _lyricVolumeSender!.send(v);
        }
        return '';
      }
      // 桌面歌词「播放队列」弹窗:点行跳播(按当前链路路由)。
      if (message.startsWith('queue_jump:')) {
        final index = int.tryParse(message.substring(11));
        if (index != null) {
          await ref
              .read(statusLyricsControllerProvider)
              .jumpToQueueIndex(index);
        }
        return '';
      }
      // 桌面歌词「流转播放」弹窗:原生层展开时来要设备列表(自己拉并推回),
      // 点某一行时把行号回传,由控制器按行号执行切换。
      // switch_pull:N / switch_push:N = 该行设备的接续箭头(↓ 接回本机 /
      // ↑ 推到该设备),与 MINI 弹窗的接续按钮同一套语义。
      if (message.startsWith('switch_pull:') ||
          message.startsWith('switch_push:')) {
        final push = message.startsWith('switch_push:');
        // 两个前缀长度相同('switch_pull:'/'switch_push:' 均为 12)。
        final index = int.tryParse(message.substring(12));
        if (index != null) {
          await ref
              .read(statusLyricsControllerProvider)
              .handoffSwitchRow(index, push: push);
        }
        return '';
      }
      if (message.startsWith('switch_pick:')) {
        final index = int.tryParse(message.substring(12));
        if (index != null) {
          await ref
              .read(statusLyricsControllerProvider)
              .pickSwitchRow(index);
        }
        return '';
      }
      switch (message) {
        case 'toggle_play_pause':
          await toggleEffectivePlayback(ref);
          break;
        case 'previous':
          // 上下曲按链路路由(直投→SOAP 推新曲 URL 给设备;投屏→POST 后端;
          // 本机→本地播放器),对齐迷你播放条 onPrevious/onNext。
          await previousEffectivePlayback(ref);
          break;
        case 'next':
          await nextEffectivePlayback(ref);
          break;
        case 'toggle_status_lyrics':
          // 托盘菜单「显示桌面歌词」:与客户端设置页开关共用同一个入口。
          await ref.read(statusLyricsControllerProvider).toggle();
          break;
        case 'cycle_playback_mode':
          // 桌面歌词浮窗「播放模式」按钮:按链路路由切换 随机/列表循环/
          // 单曲循环(直投→设备模式;投屏→后端;本机→本地),对齐迷你条。
          await cycleEffectivePlayMode(ref);
          break;
        case 'toggle_like':
          // 桌面歌词浮窗「喜欢」按钮:与主窗口喜欢按钮同一条链路。
          await ref.read(playerProvider.notifier).toggleFavorite();
          break;
        case 'switch_player_open':
          // 桌面歌词浮窗「流转播放」按钮:不回到主窗口弹窗,而是让原生层在
          // 歌词窗上方展开设备列表弹窗(内容与 MINI 播放条小弹窗一致)。
          // 这里只负责把最新设备列表拉好推过去。
          await ref
              .read(statusLyricsControllerProvider)
              .requestSwitchList();
          break;
        case 'switch_close':
          // 桌面歌词设备弹窗收起(点按钮 toggle/选行/搬移/移出悬停区):
          // 停掉设备行「正在播放」的实时刷新循环(弹窗不在了,继续重拉
          // 就是每 5s 无谓的跨端调用 + 每设备一次 HTTP)。
          ref.read(statusLyricsControllerProvider).stopSwitchAutoRefresh();
          break;
        case 'quit':
          // 托盘「退出」:先立即落盘播放状态(进度/音量,不等防抖 Timer),
          // 完成后再调 native quit 真正结束进程 —— 直接退出时 Dart 的
          // dispose flush 不执行,最近一次状态会丢。
          await ref.read(playerProvider.notifier).persistPlaybackStateNow();
          // [D-047] 缺陷：托盘 quit 的 invokeMethod 没有 try/catch，与同文件 _moveAppToBackground、
          //   _WideDragBanner._invoke 的处理不一致；非 Windows 平台会抛 MissingPluginException 直接回给
          //   message handler。建议统一静默处理。
          //   守卫用例：test/widgets/b30c_main_scaffold_cov_test.dart 托盘 quit 用例。
          await kWindowsWindowChannel.invokeMethod<void>('quit');
          break;
      }
      return '';
    });
  }

  @override
  void didUpdateWidget(covariant MainScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleVisibleBranchSync();
    if (oldWidget.networkStatusOverride != widget.networkStatusOverride) {
      if (widget.networkStatusOverride == null) {
        _startNetworkObservation();
      } else {
        _stopNetworkObservation();
      }
    }
  }

  @override
  void dispose() {
    _lyricVolumeSender?.dispose();
    _stopNetworkObservation();
    super.dispose();
  }

  void _startNetworkObservation() {
    _stopNetworkObservation();
    final monitor = ref.read(connectivityMonitorProvider);
    // [D-043] 可测性缺陷：该监听体要读到第二次事件才执行，而 ConnectivityMonitor 的
    //   _networkTypeController 是库私有 StreamController，外部（含测试）无法注入 NetworkType 事件
    //   ⇒ 301-304 行在任何测试里都打不到，真实设备上也只能等 connectivity_plus。
    //   建议：给 ConnectivityMonitor 加受控广播/单测注入口，或把该分支提取成纯函数。
    //   守卫用例：test/widgets/b30c_main_scaffold_cov_test.dart（当前无法覆盖，修完可补断言）。
    _networkTypeSubscription = monitor.networkTypeStream.listen((networkType) {
      _initialNetworkStateTimer?.cancel();
      if (!mounted || _observedNetworkType == networkType) return;
      setState(() {
        _observedNetworkType = networkType;
      });
    });
    _initialNetworkStateTimer = Timer(const Duration(milliseconds: 450), () {
      if (!mounted || _observedNetworkType != null) return;
      setState(() {
        _observedNetworkType = monitor.currentNetworkType;
      });
    });
  }

  void _stopNetworkObservation() {
    _initialNetworkStateTimer?.cancel();
    _initialNetworkStateTimer = null;
    _networkTypeSubscription?.cancel();
    _networkTypeSubscription = null;
    _observedNetworkType = null;
  }

  MusicFlowNetworkStatus _resolveNetworkStatus({
    required bool activeAddressIsHealthy,
  }) {
    final networkType = _observedNetworkType;
    if (networkType == null) return MusicFlowNetworkStatus.online;
    if (networkType == NetworkType.none) return MusicFlowNetworkStatus.offline;
    if (!activeAddressIsHealthy) return MusicFlowNetworkStatus.weak;
    return MusicFlowNetworkStatus.online;
  }

  void _scheduleVisibleBranchSync() {
    final currentIndex = widget.navigationShell.currentIndex;
    if (_lastSyncedBranchIndex == currentIndex) {
      return;
    }
    _lastSyncedBranchIndex = currentIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.navigationShell.currentIndex != currentIndex) return;
      _syncVisibleBranch(currentIndex);
    });
  }

  void _syncVisibleBranch(int branchIndex) {
    _lastSyncedBranchIndex = branchIndex;
    ref.read(currentVisibleBranchIndexProvider.notifier).state = branchIndex;
  }

  void _goToBranch(int branchIndex, {bool initialLocation = false}) {
    _syncVisibleBranch(branchIndex);
    // 点击侧栏「音乐流」等返回首页时,先把目标分支内指令式 push 的页面
    // (库列表、线路选择等)清空回根,确保是真正回到该分支首页,而非停留在子页。
    if (branchIndex >= 0 && branchIndex < widget.branchNavigatorKeys.length) {
      final branchNavigator = widget.branchNavigatorKeys[branchIndex].currentState;
      branchNavigator?.popUntil((route) => route.isFirst);
    }
    // 分支内容已回到根页面，清空侧栏高亮跟踪栈。
    if (_contentNavStack.isNotEmpty) {
      setState(_contentNavStack.clear);
    }
    widget.navigationShell.goBranch(
      branchIndex,
      initialLocation: initialLocation,
    );
  }

  Future<void> _handleBackPressed() async {
    final index = widget.navigationShell.currentIndex;
    final branchCount = widget.branchNavigatorKeys.length;

    final scaffold = scaffoldKey.currentState;
    final rootNavigator = Navigator.of(context);
    NavigatorState? branchNavigator;
    if (index >= 0 && index < branchCount) {
      final navigatorKey = widget.branchNavigatorKeys[index];
      branchNavigator = navigatorKey.currentState;
    } else {
      Logger.warnWithTag(
        _logTag,
        'index $index out of range [0, $branchCount)',
      );
    }

    final action = resolveMusicFlowBackAction(
      drawerOpen: scaffold?.isDrawerOpen ?? false,
      rootCanPop: rootNavigator.canPop(),
      branchCanPop: branchNavigator?.canPop() ?? false,
      currentBranchIndex: index,
    );

    // [D-044] 疑似冗余分支（需产品确认）：抽屉打开时返回事件会被 DrawerController 的
    //   ChildBackButtonDispatcher 先吃掉，BackButtonListener 收不到 ⇒ closeDrawer 分支（390-392）
    //   实际不会被 _handleBackPressed 走到（行为上抽屉仍会关，是 Scaffold 自己处理的）。
    //   同理 popRootNavigator（393-395）在当前单分支路由布局下也进不去。
    //   建议：确认后删除或加断言。
    //   守卫用例：test/widgets/b30c_main_scaffold_cov_test.dart 返回键相关用例。
    switch (action) {
      case MusicFlowBackAction.closeDrawer:
        Logger.infoWithTag(_logTag, 'drawer is open, closing drawer');
        scaffold?.closeDrawer();
      case MusicFlowBackAction.popRootNavigator:
        Logger.infoWithTag(_logTag, 'root navigator can pop, popping');
        rootNavigator.pop();
      case MusicFlowBackAction.popBranchNavigator:
        Logger.infoWithTag(_logTag, 'branch $index can pop, popping');
        branchNavigator?.pop();
      case MusicFlowBackAction.switchToDiscover:
        Logger.infoWithTag(
          _logTag,
          'non-home branch root reached (index=$index), switching to home tab',
        );
        _goToBranch(discoverBranchIndex);
      case MusicFlowBackAction.moveAppToBackground:
        Logger.infoWithTag(
          _logTag,
          'home branch root reached (index=0), move app to background',
        );
        await _moveAppToBackground();
    }
  }

  Future<void> _moveAppToBackground() async {
    try {
      await _appLifecycleChannel.invokeMethod<void>('moveTaskToBack');
      Logger.infoWithTag(_logTag, 'moveTaskToBack invoked');
    } on MissingPluginException {
      // Ignore on non-Android platforms where this channel is not implemented.
      Logger.warnWithTag(_logTag, 'moveTaskToBack channel missing');
    } on PlatformException {
      // Keep app state unchanged if moving to background fails.
      Logger.warnWithTag(_logTag, 'moveTaskToBack invoke failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    _scheduleVisibleBranchSync();
    // 迷你播放器常驻显示(对齐主项目前端 player-bar 始终渲染):
    // 无歌曲时展示「未在播放」占位,而不是隐藏播放控件。
    // mini 播放器可见性:编辑页「迷你播放器」开关(全局固定模块,非
    // discover 分区,默认显示)。关掉后 shell 的 showMiniPlayer=false 不留
    // 空洞;遥控块的播放控制与 mini 相互独立、不受影响。
    final bool miniPlayerVisible = ref.watch(
      homeSectionLayoutProvider.select(
        (s) => s.valueOrNull?.miniPlayerVisible ?? true,
      ),
    );
    final bool hasMiniPlayer =
        (widget.showMiniPlayerOverride ?? true) && miniPlayerVisible;
    final activeAddressIsHealthy = ref.watch(
      activeAddressProvider.select((address) {
        return address?.status == ServerAddressStatus.ok;
      }),
    );
    final networkStatus =
        widget.networkStatusOverride ??
        _resolveNetworkStatus(activeAddressIsHealthy: activeAddressIsHealthy);
    final currentBranchIndex = widget.navigationShell.currentIndex;
    final isWindowsDesktop =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final homeLabel = isWindowsDesktop
        ? loc.widgets_home
        : loc.widgets_music_flow;
    final destinations = musicFlowMainDestinations(label: homeLabel);
    final showHaos = haosEntryVisible(ref);
    final storedNavOrder = ref.watch(navOrderProvider).valueOrNull?.sidebar ??
        SidebarNavIds.defaults;
    // HAOS 入口默认不出现：本地开关关闭时从宽屏侧栏隐藏（排序仍按 id 持久化）。
    final navOrder = showHaos
        ? storedNavOrder
        : storedNavOrder
            .where((id) => id != SidebarNavIds.haos)
            .toList(growable: false);
    final currentBranchIsVisible = destinations.any(
      (destination) => destination.branchIndex == currentBranchIndex,
    );

    return BackButtonListener(
      onBackButtonPressed: () async {
        await _handleBackPressed();
        return true;
      },
      // 根级指针位置捕获:桌面端锚点弹窗据此定位到触发按钮附近。
      child: MusicFlowTapAnchorScope(
        child: SizedBox.expand(
          // clipBehavior: none —— 保持改动前「子级不被父级裁剪」的行为
          // （原先 shell 直接挂在 SizedBox.expand 下，SizedBox 不裁剪）。
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Positioned.fill(
                child: MusicFlowAppShell(
                  scaffoldKey: scaffoldKey,
                  drawer:
                      widget.drawerOverride ??
                      AppDrawer(
                        // [D-042] 已接线：AppDrawer 在抽屉动画完全收起、内容被
                        // DrawerController 卸载时回调 onReturnFocus（手势 / 遮罩 /
                        // 返回键 / Navigator.pop / closeDrawer 各关闭路径的单一
                        // 收敛点，见 lib/widgets/app_drawer.dart [D-042]），
                        // _restoreMusicFlowAppDrawerFocus 据此把焦点还给
                        // openMusicFlowAppDrawer 记录的触发控件。
                        // 守卫用例：test/widgets/b41e3_drawer_focus_test.dart。
                        onReturnFocus: _restoreMusicFlowAppDrawerFocus,
                        onOpenPage: _openPageInContentArea,
                      ),
                  body: widget.navigationShell,
                  destinations: destinations,
                  selectedBranchIndex: currentBranchIsVisible
                      ? currentBranchIndex
                      : discoverBranchIndex,
                  onDestinationSelected: (branchIndex) {
                    _goToBranch(
                      branchIndex,
                      initialLocation: branchIndex == currentBranchIndex,
                    );
                  },
                  miniPlayer: widget.miniPlayerOverride ?? const MiniPlayer(),
                  showMiniPlayer: hasMiniPlayer,
                  networkStatus: networkStatus,
                  showNavigationBar: false,
                  onOpenDrawer: openMusicFlowAppDrawer,
                  // 侧栏高亮跟随内容区实际页面：HAOS/曲库页打开时高亮对应
                  // 入口并抑制分支根的选中竖线，pop 后自动恢复。
                  selectedLibraryId: _contentNavStack.isNotEmpty
                      ? _contentNavStack.last
                      : '',
                  // Windows 宽屏侧栏曲库快捷入口(对齐箭头音乐 windowsui)。
                  // 顺序由本地持久化的拖拽排序决定（长按条目可拖动）。
                  libraryEntries: _libraryEntries(loc, navOrder),
                  onLibraryEntriesReordered: (oldIndex, newIndex) {
                    unawaited(
                      ref
                          .read(navOrderProvider.notifier)
                          .reorderSidebarVisible(
                            oldIndex,
                            newIndex,
                            showHaos: showHaos,
                          ),
                    );
                  },
                  onOpenPage: _openPageInContentArea,
                ),
              ),
              const PositionedDirectional(
                top: 0,
                start: 0,
                end: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Center(child: ConnectionBeacon()),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 当前分支的内容区导航器。Windows 宽屏下侧栏/抽屉位于分支导航器
  /// 之外，直接 Navigator.of(context) 会推到根导航器导致全屏覆盖壳；
  /// 统一改由分支导航器打开，使侧栏保持可见、仅内容区切换。
  NavigatorState? _currentBranchNavigator() {
    final index = widget.navigationShell.currentIndex;
    if (index < 0 || index >= widget.branchNavigatorKeys.length) return null;
    return widget.branchNavigatorKeys[index].currentState;
  }

  /// 把页面推入内容区（分支导航器），对齐首页横排「库」条目的行为。
  Future<void> _openPageInContentArea(Widget page, {String? navId}) async {
    final navigator = _currentBranchNavigator();
    if (navId != null && navigator != null && navigator.mounted) {
      // 记录内容区当前打开的页面，侧栏高亮跟随（pop 后恢复分支高亮）。
      setState(() => _contentNavStack.add(navId));
      try {
        await navigator.push<void>(
          MusicFlowPageRoute<void>(
            context: navigator.context,
            builder: (_) => page,
          ),
        );
      } finally {
        if (_contentNavStack.isNotEmpty && _contentNavStack.last == navId) {
          setState(() => _contentNavStack.removeLast());
        }
      }
      return;
    }
    if (navigator != null && navigator.mounted) {
      await navigator.push<void>(
        MusicFlowPageRoute<void>(
          context: navigator.context,
          builder: (_) => page,
        ),
      );
      return;
    }
    // 分支导航器尚未就绪时回退到根导航器（保持原行为）。
    await Navigator.of(context).push<void>(
      MusicFlowPageRoute<void>(context: context, builder: (_) => page),
    );
  }

  /// 侧栏「曲库」快捷入口(宽屏)。点击直接打开对应列表页,
  /// 页面内部为窗口化分页加载。对标主项目 web 端侧栏。
  ///
  /// 注意:必须是 State 的实例方法——它通过 [_openPageInContentArea]
  /// 把页面推到内容区分支导航器,而该方法依赖 State 的 widget 状态。
  List<MusicFlowSidebarLibraryEntry> _libraryEntries(
    AppLocalizations loc,
    List<String> order,
  ) {
    Future<void> open(Widget page, String navId) =>
        _openPageInContentArea(page, navId: navId);
    final selectedNavId = _contentNavStack.isNotEmpty
        ? _contentNavStack.last
        : '';

    MusicFlowSidebarLibraryEntry entry(
      String id,
      String label,
      IconData icon,
      Widget page, {
      Widget? iconWidget,
    }) {
      return MusicFlowSidebarLibraryEntry(
        id: id,
        label: label,
        icon: icon,
        iconWidget: iconWidget,
        selected: selectedNavId == id,
        onTap: () => unawaited(open(page, id)),
      );
    }

    final byId = <String, MusicFlowSidebarLibraryEntry>{
      SidebarNavIds.playlists: entry(
        SidebarNavIds.playlists,
        loc.widgets_playlists,
        AppIcons.playlist,
        const PlaylistSearchPage(),
      ),
      SidebarNavIds.music: entry(
        SidebarNavIds.music,
        loc.widgets_music,
        AppIcons.headphones,
        const SongListPage(),
      ),
      SidebarNavIds.artists: entry(
        SidebarNavIds.artists,
        loc.widgets_artists,
        AppIcons.profile,
        const ArtistListPage(),
      ),
      SidebarNavIds.albums: entry(
        SidebarNavIds.albums,
        loc.widgets_albums,
        AppIcons.album,
        const AlbumListPage(),
      ),
      SidebarNavIds.style: entry(
        SidebarNavIds.style,
        loc.style_title,
        AppIcons.equalizer,
        const StylePage(),
      ),
      SidebarNavIds.liked: entry(
        SidebarNavIds.liked,
        loc.widgets_i_like,
        AppIcons.heart,
        const StarredPage(),
      ),
      SidebarNavIds.study: entry(
        SidebarNavIds.study,
        loc.study_title,
        AppIcons.study,
        const StudyHomePage(),
      ),
      SidebarNavIds.cached: entry(
        SidebarNavIds.cached,
        loc.offline_cache_cached_songs_title,
        AppIcons.offline,
        const OfflineCachedSongsPage(),
      ),
      SidebarNavIds.haos: entry(
        SidebarNavIds.haos,
        loc.widgets_haos,
        AppIcons.router,
        const HaosPage(),
        // HAOS 入口使用 Home Assistant 官方品牌 logo（矢量绘制）。
        iconWidget: const HaosBrandIcon(),
      ),
    };

    final entries = <MusicFlowSidebarLibraryEntry>[];
    for (final id in order) {
      final entry = byId[id];
      if (entry != null) entries.add(entry);
    }
    return entries;
  }
}
