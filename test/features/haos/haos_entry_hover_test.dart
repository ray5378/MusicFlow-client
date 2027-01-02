// 入口条目悬停浮起回归测试：
// 统一规格——侧边栏/抽屉/设置等行级条目共用同一套悬停浮起：
// 1) 行形态（sheen: false）：hover 上浮 5px + 圆角外侧歌单卡片同款立体阴影；
//    外层不铺底色（底色交由行内 Pressable 的 InkWell 8% 统一绘制，避免两层
//    叠色把粉色压暗）；不带扫光；
// 2) 卡片形态（sheen: true）：hover 额外触发一次扫光，并铺歌曲行同款底色；
// 3) 选中态：卡片形态沿用原底只浮起；行形态阴影只画圆角外侧，不透明底色下
//    不透黑（对齐歌曲行「正在播放」的处理）；
// 4) 接线：同一列里的所有侧边栏条目（无论是否 HAOS）都被统一包裹，
//    HAOS 不再单独特殊化。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/features/haos/widgets/haos_brand_icon.dart';
import 'package:musicflow_client/features/haos/widgets/haos_entry_hover_float.dart';
import 'package:musicflow_client/features/settings/widgets/music_flow_settings_components.dart';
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
    testWidgets('悬停：上浮 5px + 阴影只画外侧，外层不铺底色', (tester) async {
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
      // 常态：不位移、无底色、无行内阴影。
      expect(before.transform!.getTranslation().y, 0);
      expect((before.decoration as BoxDecoration).color, isNull);
      expect((before.decoration as BoxDecoration).boxShadow, isNull);

      final gesture = await _hover(tester, find.byType(HaosEntryHoverFloat));
      final after = tester.widget<AnimatedContainer>(container);
      expect(after.transform!.getTranslation().y, -kMusicFlowHoverLift);
      // 底色交给行内 Pressable 的 InkWell 8% 统一绘制；外层不铺第二层底色，
      // 否则与 InkWell 叠色会把粉色压暗（视频里的暗灰粉底）。
      expect((after.decoration as BoxDecoration).color, isNull);
      // 阴影走圆角外侧层，不进行内 decoration。
      expect((after.decoration as BoxDecoration).boxShadow, isNull);
      expect(
        find.descendant(
          of: find.byType(HaosEntryHoverFloat),
          matching: find.byKey(const Key('music-flow-hover-shadow-outside')),
        ),
        findsOneWidget,
      );

      await gesture.moveTo(const Offset(-100, -100));
      await tester.pump();
      // 移出回落。
      final rested = tester.widget<AnimatedContainer>(container);
      expect(rested.transform!.getTranslation().y, 0);
    });

    testWidgets('行形态不带扫光层（悬停后无扫光 CustomPaint）', (tester) async {
      await tester.pumpWidget(
        _wrap(const HaosEntryHoverFloat(child: SizedBox(width: 200, height: 48))),
      );
      final gesture = await _hover(tester, find.byType(HaosEntryHoverFloat));
      await tester.pump(const Duration(milliseconds: 60));
      // 行形态只保留圆角外侧阴影绘制层，不应出现扫光层。
      expect(
        find.descendant(
          of: find.byType(HaosEntryHoverFloat),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is CustomPaint &&
                '${widget.painter.runtimeType}'.contains('Sheen'),
          ),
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

    testWidgets('卡片形态悬停铺歌曲行同款高亮底色', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const HaosEntryHoverFloat(
            sheen: true,
            borderRadius: BorderRadius.all(Radius.circular(12)),
            child: SizedBox(width: 64, height: 64),
          ),
        ),
      );
      final container = _floatContainer(find.byType(HaosEntryHoverFloat));
      final gesture = await _hover(tester, find.byType(HaosEntryHoverFloat));
      final after = tester.widget<AnimatedContainer>(container);
      expect(
        (after.decoration as BoxDecoration).color,
        musicFlowSongRowHoverFill(tester.element(container)),
      );
      await gesture.removePointer();
    });
  });

  group('选中态', () {
    testWidgets('行形态选中：悬停仍上浮，阴影只画外侧不透黑', (tester) async {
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
      // 行透明：阴影不能留在行内 decoration（会从透明行底下透出来压成黑斑），
      // 改由外层「只画圆角外侧」的阴影层承接（对齐歌曲行正在播放的处理）。
      expect((after.decoration as BoxDecoration).boxShadow, isNull);
      expect(
        find.byKey(const Key('music-flow-hover-shadow-outside')),
        findsOneWidget,
      );
      await gesture.removePointer();
    });
  });

  group('侧边栏条目接线（全部同级条目统一）', () {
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

    testWidgets('非 HAOS 条目（IconData）同样被包裹——HAOS 不再特殊化', (tester) async {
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
      expect(find.byType(MusicFlowHoverFloat), findsOneWidget);
      expect(find.byType(HaosEntryHoverFloat), findsOneWidget);
    });

    testWidgets('分支目的地条目同样被包裹', (tester) async {
      await tester.pumpWidget(
        _wrap(
          ShellSidebarDestination(
            destination: const MusicFlowShellDestination(
              branchIndex: 1,
              label: '歌单',
              icon: AppIcons.playlist,
              selectedIcon: AppIcons.playlist,
            ),
            selected: false,
            onPressed: () {},
          ),
          height: 90,
        ),
      );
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

    testWidgets('折叠态非 HAOS 条目同样包裹（Tooltip 保留）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          ShellSidebarIconEntry(
            label: '歌单',
            icon: AppIcons.playlist,
            onPressed: () {},
          ),
          height: 80,
        ),
      );
      expect(find.byType(MusicFlowHoverFloat), findsOneWidget);
      expect(find.byTooltip('歌单'), findsOneWidget);
    });

    testWidgets('设置行统一包裹（含 HAOS 入口开关行）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          MusicFlowToggleSettingRow(
            icon: AppIcons.router,
            iconWidget: const HaosBrandIcon(size: 22),
            title: 'HAOS 入口',
            value: false,
            onChanged: (_) {},
          ),
          height: 90,
        ),
      );
      expect(find.byType(HaosEntryHoverFloat), findsOneWidget);
    });
  });
}
