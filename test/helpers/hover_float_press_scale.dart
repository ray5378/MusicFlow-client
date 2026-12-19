// 浮窗卡片（MusicFlowHoverFloat）点击不再缩小的回归断言。
//
// 浮窗卡片本身已有悬停上浮/阴影/底色变化，按下时的 0.94 缩放会显得突兀；
// 因此所有 MusicFlowHoverFloat 内部的卡片级 MusicFlowPressable 都应显式传
// `enablePressScale: false`。本 helper 断言卡片内最外层 Pressable 已关闭缩放。
import 'package:flutter_test/flutter_test.dart';
import 'package:musicflow_client/core/design/music_flow_design.dart';

void expectHoverFloatCardDoesNotShrink(WidgetTester tester, Finder card) {
  final pressables = find.descendant(
    of: card,
    matching: find.byType(MusicFlowPressable),
  );
  expect(pressables, findsWidgets, reason: '$card 内应包含 MusicFlowPressable');
  final outer = tester.widget<MusicFlowPressable>(pressables.first);
  expect(
    outer.enablePressScale,
    isFalse,
    reason: '$card 的浮窗卡片 Pressable 应设置 enablePressScale: false（点击不缩小）',
  );
}
