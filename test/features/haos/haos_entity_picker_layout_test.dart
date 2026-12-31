// TEMP-DIAG：复现「添加实体 → 选择实体 → 全局阴影遮盖」问题。
import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/features/haos/logic/haos_strings.dart';
import 'package:musicflow_client/features/haos/state/haos_controller.dart';
import 'package:musicflow_client/features/haos/widgets/add_card_dialog.dart';

void main() {
  testWidgets('add card dialog -> pick entity -> picker renders', (
    tester,
  ) async {
    final strings = await HaosStrings.load('zh');
    late BuildContext pageCtx;
    String? exception;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            extensions: <ThemeExtension<dynamic>>[
              MusicFlowColors.light(),
              MusicFlowTypography.standard(MusicFlowColors.light()),
            ],
          ),
          home: Navigator(
            onGenerateRoute: (settings) => MaterialPageRoute<void>(
              builder: (context) {
                pageCtx = context;
                return const Scaffold(body: SizedBox());
              },
            ),
          ),
        ),
      ),
    );

    // 打开添加卡片弹窗（根导航器）。
    unawaited(
      showHaosAddCardDialog(pageCtx, strings: strings).then(
        (_) {},
        onError: (Object e) {
          exception = '$e';
        },
      ),
    );
    await tester.pumpAndSettle();

    // 点「选择实体」按钮。
    final pickBtn = find.text(strings.t('haos.editor.pickEntity'));
    expect(pickBtn, findsOneWidget, reason: '添加卡片弹窗应显示「选择实体」按钮');
    await tester.tap(pickBtn);
    await tester.pumpAndSettle();

    if (exception != null) {
      fail('dialog chain threw: $exception');
    }

    // 实体选择器应真实渲染（搜索框/标题可见），而不是只剩遮罩。
    expect(find.byType(TextField), findsWidgets, reason: '选择器应有搜索框');
    expect(
      find.text(strings.t('haos.picker.searchPlaceholder')),
      findsOneWidget,
      reason: '实体选择器对话框应渲染出搜索框占位文案',
    );
  });
}
