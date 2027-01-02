// HAOS 入口悬停浮起回归测试：
// 1) 行形态（侧边栏/抽屉/设置条目）：hover 上浮 5px + 底部立体阴影 + 底色高亮，
//    不带扫光（对齐歌曲行规格）；
// 2) 卡片形态（顶部分类导航 HAOS 方卡）：hover 额外触发一次扫光（对齐歌单卡片）；
// 3) 选中态悬停不换底色（对齐「正在播放」歌曲行：沿用原底只浮起）；
// 4) 接线：侧边栏 Widget 图标条目（HAOS）被 HaosEntryHoverFloat 包裹，
//    其余条目（IconData 条目）不受影响。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/features/haos/widgets/haos_brand_icon.dart';
import 'package:musicflow_client/features/haos/widgets/haos_entry_hover_float.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';
import 'package:musicflow_client/widgets/music_flow_app_shell/shell_destinations.dart';

Widget _wrap(Widget child, {double width = 320, double height = 140}) {
  return MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: AppTheme.light(),
    home: Scaffold(
      body: Center(
        child: SizedBox(width: width, height: height, child: child),
      ),
    ),
  );
}

// 把鼠标指针移入目标中心，触发 MouseRegion 的 onEnter。
Future<TestGesture> _hover(WidgetTester tester, Finder target) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: tester.getCenter(target));
  addTearDown(gesture.removePointer);
  await tester.pump();
  return gesture;
}

// HoverFloat 内部承载上浮/底色的 AnimatedContainer。
Finder _floatContainer(Finder within) {
  return find.descendant(of: within, matching: find.byType(AnimatedContainer));
}

void main() {
  group('HaosEntryHoverFloat 行形态（sheen: false）', () {
    testWidgets('悬停：上浮 5px 且铺歌曲行同款高亮底色', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const HaosEntryHoverFloat(
            borderRadius: BorderRadius.all(Radius.circular(12)),
            child: SizedBox(width: 200, height: 48),
          ),
        ),
      );

      final container = _floatContainer(find.byType(HaosEntryHoverFloat));
      final before = tester.widget<AnimatedContainer>(container);
      // 常态：不位移，底色为全透明的悬停底色占位（与悬停色同构，可插值）。
      expect(before.transform!.getTranslation().y, 0);
      expect(
        (before.decoration as BoxDecoration).color,
        musicFlowSongRowHoverFill(
          tester.element(container),
        ).withValues(alpha: 0),
      );

      final gesture = await _hover(tester, find.byType(HaosEntryHoverFloat));
      final after = tester.widget<AnimatedContainer>(container);
      expect(after.transform!.getTranslation().y, -kMusicFlowHoverLift);
      expect(
        (after.decoration as BoxDecoration).color,
        musicFlowSongRowHoverFill(tester.element(container)),
      );

      await gesture.moveTo(const Offset(-100, -100));
      await tester.pump();
      // 移出回落。
      final rested = tester.widget<AnimatedContainer>(container);
      expect(rested.transform!.getTranslation().y, 0);
    });

    testWidgets('行形态不带扫光层（悬停后无扫光 CustomPaint）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const HaosEntryHoverFloat(child: SizedBox(width: 200, height: 48)),
        ),
      );
      final gesture = await _hover(tester, find.byType(HaosEntryHoverFloat));
      await tester.pump(const Duration(milliseconds: 60));
      // 扫光层在 HaosEntryHoverFloat 子树内：行形态不应出现。
      expect(
        find.descendant(
          of: find.byType(HaosEntryHoverFloat),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
      await gesture.removePointer();
    });
  });

  group('HaosEntryHoverFloat 卡片形态（sheen: true）', () {
    testWidgets('悬停触发一次斜向扫光', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const HaosEntryHoverFloat(
            sheen: true,
            borderRadius: BorderRadius.all(Radius.circular(12)),
            child: SizedBox(width: 64, height: 64),
          ),
        ),
      );
      expect(
        find.descendant(
          of: find.byType(HaosEntryHoverFloat),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
      final gesture = await _hover(tester, find.byType(HaosEntryHoverFloat));
      await tester.pump(const Duration(milliseconds: 60));
      // 扫光进度 > 0 时由 CustomPaint 绘制高光带。
      expect(
        find.descendant(
          of: find.byType(HaosEntryHoverFloat),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );
      await gesture.removePointer();
    });
  });

  group('选中态', () {
    testWidgets('悬停仍上浮，但不铺悬停底色（沿用选中底）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const HaosEntryHoverFloat(
            selected: true,
            child: SizedBox(width: 200, height: 48),
          ),
        ),
      );
      final container = _floatContainer(find.byType(HaosEntryHoverFloat));
      final gesture = await _hover(tester, find.byType(HaosEntryHoverFloat));
      final after = tester.widget<AnimatedContainer>(container);
      expect(after.transform!.getTranslation().y, -kMusicFlowHoverLift);
      expect((after.decoration as BoxDecoration).color, isNull);
      // 选中态行透明：阴影不能留在行内 decoration（会从透明行底下透出来压成黑斑），
      // 改由外层「只画圆角外侧」的阴影层承接（对齐歌曲行正在播放的处理）。
      expect((after.decoration as BoxDecoration).boxShadow, isNull);
      expect(
        find.byKey(const Key('music-flow-hover-shadow-outside')),
        findsOneWidget,
      );
      await gesture.removePointer();
    });
  });

  group('侧边栏条目接线', () {
    testWidgets('HAOS 条目（Widget 图标）被 HaosEntryHoverFloat 包裹', (tester) async {
      await tester.pumpWidget(
        _wrap(
          ShellSidebarActionEntry(
            label: 'HAOS',
            icon: AppIcons.router,
            iconWidget: const HaosBrandIcon(),
            onPressed: () {},
          ),
          height: 90,
        ),
      );
      expect(find.byType(MusicFlowHoverFloat), findsOneWidget);
      expect(find.byType(HaosEntryHoverFloat), findsOneWidget);
    });

    testWidgets('折叠态 HAOS 条目同样包裹（Tooltip 保留）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          ShellSidebarIconEntry(
            label: 'HAOS',
            icon: AppIcons.router,
            iconWidget: const HaosBrandIcon(),
            onPressed: () {},
          ),
          height: 80,
        ),
      );
      expect(find.byType(MusicFlowHoverFloat), findsOneWidget);
      expect(find.byTooltip('HAOS'), findsOneWidget);
    });

    testWidgets('非 HAOS 条目（IconData）不包裹，维持既有悬停行为', (tester) async {
      await tester.pumpWidget(
        _wrap(
          ShellSidebarActionEntry(
            label: '歌单',
            icon: AppIcons.playlist,
            onPressed: () {},
          ),
          height: 90,
        ),
      );
      expect(find.byType(MusicFlowHoverFloat), findsNothing);
      expect(find.byType(HaosEntryHoverFloat), findsNothing);
    });
  });
}
