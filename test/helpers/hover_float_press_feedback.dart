// 浮窗卡片（MusicFlowHoverFloat）点击反馈回归断言。
//
// 浮窗卡片本身已有悬停上浮/阴影/底色变化，点击时不应再叠加内部反馈：
// - 按下不再缩小（MusicFlowPressable 已全局移除按压缩放）；
// - 卡片内最外层 Pressable 显式传透明 pressedOverlayColor，关闭点击时出现
//   的内部「二次高亮」小块（交由外层 HoverFloat / 正在播放底板统一反馈）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicflow_client/core/design/music_flow_design.dart';

void expectHoverFloatCardHasNoPressFeedback(
  WidgetTester tester,
  Finder card,
) {
  final pressables = find.descendant(
    of: card,
    matching: find.byType(MusicFlowPressable),
  );
  expect(pressables, findsWidgets, reason: '$card 内应包含 MusicFlowPressable');
  final outer = tester.widget<MusicFlowPressable>(pressables.first);
  expect(
    outer.pressedOverlayColor,
    Colors.transparent,
    reason:
        '$card 的浮窗卡片 Pressable 应设置 pressedOverlayColor: Colors.transparent'
        '（关闭点击时的内部二次高亮）',
  );
}
