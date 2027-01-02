import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/components/music_flow_pressable.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/widgets/window_drag_exclusion.dart';
import 'package:musicflow_client/widgets/windows_title_bar.dart';

/// Windows 顶部 40px 拖拽条会盖住页面顶栏按钮（HAOS 返回键、侧边栏菜单键）。
/// 验证：落在顶栏按钮上的指针不再被拖拽条吃掉，按钮可点；空白处仍可拖窗口。
void main() {
  final List<String> calls = <String>[];

  void mockChannel() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(kWindowsWindowChannel, (call) async {
      calls.add(call.method);
      return null;
    });
  }

  void clearChannel() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(kWindowsWindowChannel, null);
  }

  Future<void> pumpWithContent(
    WidgetTester tester,
    VoidCallback onPressed,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        theme: AppTheme.light(),
        builder: (context, child) => Stack(
          children: <Widget>[
            child ?? const SizedBox.shrink(),
            const WindowsWindowChrome(),
          ],
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 8, top: 8),
              child: MusicFlowPressable(
                semanticLabel: 'back',
                onPressed: onPressed,
                child: const SizedBox(width: 48, height: 48),
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  testWidgets('顶栏按钮不被拖拽条遮挡：可点击且不触发窗口拖动', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      calls.clear();
      mockChannel();
      var pressed = 0;
      await pumpWithContent(tester, () => pressed++);

      expect(WindowDragExclusionRegistry.contains(const Offset(32, 32)), isTrue);

      await tester.tapAt(const Offset(32, 32));
      await tester.pump();
      expect(pressed, 1, reason: '顶栏按钮应收到点击');
      expect(calls.where((m) => m == 'start_move'), isEmpty);

      // 空白区域仍由拖拽条接管：拖动窗口。
      await tester.dragFrom(const Offset(400, 20), const Offset(60, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(calls, contains('start_move'));
    } finally {
      clearChannel();
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('无登记的交互区域时拖拽条照常工作', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      calls.clear();
      mockChannel();
      await pumpWithContent(tester, () {});
      expect(
        WindowDragExclusionRegistry.contains(const Offset(32, 32)),
        isTrue,
        reason: '宿主内的按钮自身已经登记',
      );
      expect(
        WindowDragExclusionRegistry.contains(const Offset(600, 20)),
        isFalse,
      );
    } finally {
      clearChannel();
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
