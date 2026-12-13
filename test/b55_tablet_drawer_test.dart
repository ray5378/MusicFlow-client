// b55 —— 安卓平板导航改为抽拉式抽屉：与手机一致。
//
// 覆盖 forceDrawer 断点开关：
//   * 纯函数 navigationClass：forceDrawer=true 时任意宽度都折算成 compact；
//     false 时沿用按宽度的 medium/expanded 分派（桌面侧栏不受影响）。
//   * UI：forceDrawer + 平板宽度(1280) 的 shell 走 compact 导航结构，
//     抽屉可经 Scaffold 打开；宽屏常驻侧栏不出现。
//   * shouldShowPageDrawerTrigger 在 forceDrawer 下宽屏也返回 true。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/widgets/main_scaffold.dart';
import 'package:musicflow_client/widgets/music_flow_app_shell/music_flow_app_shell.dart';
import 'package:musicflow_client/widgets/music_flow_app_shell/music_flow_network_status_bar.dart';
import 'package:musicflow_client/widgets/music_flow_app_shell/music_flow_shell_navigation.dart';

const _destinations = <MusicFlowShellDestination>[
  MusicFlowShellDestination(
    branchIndex: 0,
    label: '音乐流',
    icon: AppIcons.home,
    selectedIcon: AppIcons.homeFilled,
  ),
];

void main() {
  group('forceDrawer navigationClass (pure)', () {
    test('forceDrawer=false keeps width-based classification', () {
      final b = MusicFlowBreakpoints.standard;
      expect(b.navigationClass(599), MusicFlowWindowClass.compact);
      expect(b.navigationClass(600), MusicFlowWindowClass.medium);
      expect(b.navigationClass(840), MusicFlowWindowClass.expanded);
    });

    test('forceDrawer=true folds every width to compact', () {
      final b = MusicFlowBreakpoints.standard.copyWith(forceDrawer: true);
      for (final w in <double>[320, 599, 600, 839, 840, 1280, 1920]) {
        expect(b.navigationClass(w), MusicFlowWindowClass.compact,
            reason: 'width=$w');
      }
    });

    test('forceDrawer survives copyWith and does not leak to standard', () {
      expect(MusicFlowBreakpoints.standard.forceDrawer, isFalse);
      final b = MusicFlowBreakpoints.standard.copyWith(forceDrawer: true);
      expect(b.forceDrawer, isTrue);
      expect(b.copyWith().forceDrawer, isTrue);
      expect(b.copyWith(forceDrawer: false).forceDrawer, isFalse);
    });
  });

  group('shouldShowPageDrawerTrigger follows forceDrawer', () {
    Future<void> pumpProbe(WidgetTester tester, {
      required bool forceDrawer,
      required double width,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          theme: AppTheme.light(forceDrawer: forceDrawer),
          home: Builder(
            builder: (context) => Text(
              shouldShowPageDrawerTrigger(context) ? 'drawer' : 'wide',
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('tablet width WITHOUT forceDrawer hides drawer trigger',
        (tester) async {
      await pumpProbe(tester, forceDrawer: false, width: 1280);
      expect(find.text('wide'), findsOneWidget);
    });

    testWidgets('tablet width WITH forceDrawer shows drawer trigger',
        (tester) async {
      await pumpProbe(tester, forceDrawer: true, width: 1280);
      expect(find.text('drawer'), findsOneWidget);
    });
  });

  group('shell structure under forceDrawer', () {
    testWidgets('tablet width + forceDrawer uses compact navigation + drawer',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.reset);

      final scaffoldKey = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            theme: AppTheme.light(forceDrawer: true),
            home: MediaQuery(
              data: MediaQueryData(size: const Size(1280, 900)),
              child: MusicFlowAppShell(
                scaffoldKey: scaffoldKey,
                drawer: const SizedBox(key: ValueKey<String>('app-drawer')),
                destinations: _destinations,
                selectedBranchIndex: 0,
                onDestinationSelected: (_) {},
                showMiniPlayer: false,
                networkStatus: MusicFlowNetworkStatus.online,
                miniPlayer: const SizedBox(height: 72),
                body: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 走 compact：无常驻 medium/expanded 导航结构。
      expect(find.byKey(const ValueKey<String>('musicflow-medium-navigation')),
          findsNothing);
      expect(find.byKey(const ValueKey<String>('musicflow-expanded-navigation')),
          findsNothing);
      // 抽屉尚未打开时不可见，打开后可见（Scaffold.drawer 已接线）。
      expect(find.byKey(const ValueKey<String>('app-drawer')), findsNothing);
      scaffoldKey.currentState!.openDrawer();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('app-drawer')), findsOneWidget);
    });
  });
}
