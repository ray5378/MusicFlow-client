import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/l10n/localizations.dart';
import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/core/utils/toast_notifier.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

import 'package:musicflow_client/features/auth/pages/login_page.dart';
import 'package:musicflow_client/core/services/app_update_installer.dart';
import 'package:musicflow_client/features/settings/services/startup_update_checker.dart';
import 'package:musicflow_client/features/haos/state/haos_controller.dart';
import 'package:musicflow_client/providers/auth/auth_provider.dart';
import 'package:musicflow_client/providers/cast/cast_peer_provider.dart';
import 'package:musicflow_client/providers/ui/theme_provider.dart';
import 'package:musicflow_client/providers/ui/locale_provider.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/widgets/main_scaffold.dart';
import 'package:musicflow_client/widgets/windows_title_bar.dart'
    show WindowsOuterBorder, WindowsWindowChrome, isWindowsDesktop;
import 'package:musicflow_client/features/discover/pages/discover_page.dart';
import 'package:musicflow_client/features/library/pages/edit_library_page.dart';

/// 应用主入口 Widget
class App extends ConsumerWidget {
  const App({super.key});

  bool _isDesktopScaledPlatform() {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS;
  }

  double _resolveDesktopTextScale(MediaQueryData mediaQueryData) {
    final width = mediaQueryData.size.width;
    final shortestSide = mediaQueryData.size.shortestSide;
    final longestPhysicalSide =
        mediaQueryData.size.longestSide * mediaQueryData.devicePixelRatio;

    if (longestPhysicalSide >= 3800 || width >= 2200 || shortestSide >= 1400) {
      return 0.86;
    }
    if (longestPhysicalSide >= 3000 || width >= 1800 || shortestSide >= 1100) {
      return 0.90;
    }
    if (longestPhysicalSide >= 2400 || width >= 1440 || shortestSide >= 900) {
      return 0.95;
    }
    return 1.0;
  }

  VisualDensity _resolveDesktopVisualDensity(double scaleFactor) {
    if (scaleFactor <= 0.86) {
      return const VisualDensity(horizontal: -2, vertical: -2);
    }
    if (scaleFactor <= 0.90) {
      return const VisualDensity(horizontal: -1.5, vertical: -1.5);
    }
    if (scaleFactor < 1.0) {
      return const VisualDensity(horizontal: -1, vertical: -1);
    }
    return VisualDensity.standard;
  }

  SystemUiOverlayStyle _systemUiOverlayStyle(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      systemStatusBarContrastEnforced: false,
      systemNavigationBarColor: theme.scaffoldBackgroundColor,
      systemNavigationBarDividerColor: theme.dividerColor,
      systemNavigationBarIconBrightness: dark
          ? Brightness.light
          : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final themeSettings = ref.watch(themeSettingsProvider);
    final languageSettings = ref.watch(appLanguageProvider);
    // 同步当前语言偏好到无 BuildContext 的 l10n 通道（拦截器/通知器/解析器用）。
    updateCurrentAppLanguage(languageSettings.preference);
    // 安卓端（手机 + 平板）统一抽拉式抽屉导航：与手机一致，平板不再用常驻侧栏。
    // 桌面(Windows)与其它平台维持按宽度的常驻侧栏（对齐箭头音乐桌面布局）。
    final bool forceDrawer =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

    return MaterialApp.router(
      theme: AppTheme.light(
        seedColor: themeSettings.seedColor,
        forceDrawer: forceDrawer,
      ),
      darkTheme: AppTheme.dark(
        seedColor: themeSettings.seedColor,
        forceDrawer: forceDrawer,
      ),
      themeMode: themeSettings.mode,
      locale: languageSettings.effectiveLocale(),
      supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      onGenerateTitle: (context) => AppLocalizations.of(context).app_title,
      routerConfig: router,
      // 注意：不能用 MaterialApp.router 的 navigatorKey（该构造没有此参数）；
      // 根 Navigator 由 GoRouter 持有（navigatorKey: rootNavigatorKey）。
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ToastNotifier.flush();
        });
        final mediaQueryData = MediaQuery.of(context);
        Widget content = child!;
        if (_isDesktopScaledPlatform()) {
          final desktopTextScale = _resolveDesktopTextScale(mediaQueryData);
          final desktopVisualDensity = _resolveDesktopVisualDensity(
            desktopTextScale,
          );

          // High-DPI desktop windows can feel oversized with the default
          // metrics. Apply a mild adaptive scale-down for Windows/macOS while
          // leaving smaller desktop windows untouched.
          content = MediaQuery(
            data: mediaQueryData.copyWith(
              textScaler: TextScaler.linear(
                mediaQueryData.textScaler.scale(1.0) * desktopTextScale,
              ),
            ),
            child: Theme(
              data: Theme.of(
                context,
              ).copyWith(visualDensity: desktopVisualDensity),
              child: content,
            ),
          );
        }

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: _systemUiOverlayStyle(context),
          // 启动后延迟在后台检查更新（仅 Windows / Android），
          // 有新版本时弹出可关闭的提示框。
          child: StartupUpdateCheckScope(
            navigatorKey: rootNavigatorKey,
            // Android 上「发现新版本 → 前往下载」改走内置更新：直下 apk →
            // 校验 → 唤起系统安装器，全程不离开应用。
            // 其它平台传 null ⇒ 仍按原样用系统浏览器（行为一个字节都不变）。
            installer:
                (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                ? (updateContext, updateResult) =>
                      AppUpdateInstaller.install(updateContext, updateResult)
                : null,
            // Windows 无系统标题栏：窗口控制按钮 + 顶部拖拽条挂在
            // MaterialApp.builder 层（Navigator/Overlay 之外），
            // 保证任何页面、任何弹窗（流转播放、发现新版本……）打开时，
            // 顶部依旧可以拖动窗口、双击最大化。此前它挂在 MainScaffold
            // 内部，被模态路由盖住 → 「弹窗顶部无法拖动」。
            child: isWindowsDesktop
                ? Stack(
                    children: <Widget>[
                      // 窗口四周细黑边：Windows 无系统标题栏，需要明确窗口边界。
                      WindowsOuterBorder(child: content),
                      const WindowsWindowChrome(),
                    ],
                  )
                : content,
          ),
        );
      },
    );
  }
}

/// 路由配置
final _homeBranchNavigatorKey = GlobalKey<NavigatorState>();

final _branchNavigatorKeys = <GlobalKey<NavigatorState>>[
  _homeBranchNavigatorKey,
];

final routerProvider = Provider<GoRouter>((ref) {
  // 监听认证状态变化
  ref.listen<AuthState>(authStateProvider, (previous, next) {
    // 登录成功 → 注册本机 peer 并启动心跳保活(对齐主项目前端 registerLocalPeer)。
    if (next.isAuthenticated && !(previous?.isAuthenticated ?? false)) {
      unawaited(
        ref.read(castPeerControllerProvider.notifier).registerAndHeartbeat(),
      );
      // 实例化 keep-alive HAOS 控制器：登录后即在后台拉取仪表板并建立
      // WS 常驻连接（卡片状态实时；摄像头仍只在显示到画面时才拉流）。
      ref.read(haosControllerProvider);
    }
    // 登出 → 停止心跳与投屏轮询,回本机；同时销毁 HAOS 常驻连接。
    if (!next.isAuthenticated && (previous?.isAuthenticated ?? false)) {
      ref.read(castPeerControllerProvider.notifier).stopHeartbeat();
      unawaited(ref.read(castPeerControllerProvider.notifier).backToLocal());
      ref.invalidate(haosControllerProvider);
    }

    // 当认证状态变化时，刷新路由
    final wasAuth = previous?.isAuthenticated ?? false;
    final wasInit = previous?.isInitializing ?? true;

    // 认证状态变化 OR 初始化完成 → 执行路由跳转
    if (wasAuth != next.isAuthenticated || (wasInit && !next.isInitializing)) {
      Logger.infoWithTag(
        'ROUTER',
        'auth changed: auth=$wasAuth->${next.isAuthenticated} init=$wasInit->${next.isInitializing}',
      );
      rootNavigatorKey.currentState?.context.go(
        next.isAuthenticated ? '/home' : '/login',
      );
    }
  });

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/home',
    redirect: (context, state) {
      final authState = ref.read(authStateProvider);
      final isGoingToLogin = state.matchedLocation == '/login';
      final isAddingLibrary = state.uri.queryParameters['add'] == 'true';

      // 初始化中，不做任何重定向，保持在 /home
      if (authState.isInitializing) {
        return null;
      }

      // 如果已认证且正在去登录页，且不是为了添加新库，重定向到主页
      if (authState.isAuthenticated && isGoingToLogin && !isAddingLibrary) {
        return '/home';
      }

      // 如果未认证且不在登录页，重定向到登录页
      if (!authState.isAuthenticated && !isGoingToLogin) {
        return '/login';
      }

      return null;
    },
    routes: [
      // 登录页
      GoRoute(
        path: '/login',
        pageBuilder: (context, state) => MusicFlowTransitionPage<void>(
          key: state.pageKey,
          name: state.name ?? state.path,
          arguments: <String, String>{
            ...state.pathParameters,
            ...state.uri.queryParameters,
          },
          restorationId: state.pageKey.value,
          child: const LoginPage(),
        ),
      ),
      // Library Edit
      GoRoute(
        path: '/library/edit/:id',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => MusicFlowTransitionPage<void>(
          key: state.pageKey,
          name: state.name ?? state.path,
          arguments: <String, String>{
            ...state.pathParameters,
            ...state.uri.queryParameters,
          },
          restorationId: state.pageKey.value,
          child: EditLibraryPage(libraryId: state.pathParameters['id']!),
        ),
      ),
      // StatefulShellRoute 为主要导航结构(探索分支已移除,仅音乐流)
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return MainScaffold(
            navigationShell: navigationShell,
            branchNavigatorKeys: _branchNavigatorKeys,
          );
        },
        branches: [
          // Tab 1: 音乐流
          StatefulShellBranch(
            navigatorKey: _homeBranchNavigatorKey,
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => const DiscoverPage(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
