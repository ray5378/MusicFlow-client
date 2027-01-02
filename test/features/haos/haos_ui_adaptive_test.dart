/// HAOS UI 自适应回归测试：
/// 1) tile/button 卡片行高自适应文字内容（窄格两行名称 + 状态行不再被裁剪），
///    安卓与 Windows 共用同一 widget 层，本组测试即两端行为基线；
/// 2) 窄屏工具栏「更多」按钮与视图页签同行（不再掉到第二行）；
/// 3) HAOS 入口品牌图标（HA 官方 logo 字形）与 keep-alive 常驻连接控制器。
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/data/sources/subsonic_api_client.dart';
import 'package:musicflow_client/features/haos/api/haos_api.dart';
import 'package:musicflow_client/features/haos/logic/haos_strings.dart';
import 'package:musicflow_client/features/haos/logic/icon_wall.dart';
import 'package:musicflow_client/features/haos/models/haos_models.dart';
import 'package:musicflow_client/features/haos/pages/haos_page.dart';
import 'package:musicflow_client/features/haos/state/haos_controller.dart';
import 'package:musicflow_client/features/haos/widgets/haos_brand_icon.dart';
import 'package:musicflow_client/features/haos/widgets/haos_cards.dart';
import 'package:musicflow_client/features/haos/widgets/icon_wall.dart';
import 'package:musicflow_client/features/haos/widgets/haos_icon.dart';
import 'package:musicflow_client/features/haos/widgets/haos_ui.dart';
import 'package:musicflow_client/providers/library/library_provider.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';

class _FakeHaosApi extends HaosApi {
  _FakeHaosApi() : super(SubsonicApiClient(dio: Dio()));

  @override
  Future<HaosStatus> fetchStatus() async =>
      HaosStatus(configured: true, connected: true, state: 'connected');

  @override
  Future<HaosDashboardResponse> fetchDashboard() async {
    final view = HaosView(
      id: 'v1',
      title: '我的家',
      sections: <HaosSection>[
        HaosSection(
          id: 'sec-1',
          cards: <HaosCard>[HaosCard(id: 'card-1', type: 'tile')],
        ),
      ],
    );
    return HaosDashboardResponse(
      version: 1,
      dashboard: HaosDashboard(views: <HaosView>[view]),
    );
  }
}

Widget _wrap(
  Widget child, {
  Size? size,
  List<Override> overrides = const <Override>[],
}) {
  if (size != null) {
    // 由调用方通过 tester.view 设置视口，这里只负责主题与本地化。
  }
  return ProviderScope(
    overrides: <Override>[
      haosApiProvider.overrideWithValue(_FakeHaosApi()),
      activeLibraryProvider.overrideWithValue(null),
      ...overrides,
    ],
    child: MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        extensions: <ThemeExtension<dynamic>>[
          MusicFlowColors.light(),
          MusicFlowTypography.standard(MusicFlowColors.light()),
        ],
      ),
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  late HaosStrings s;

  setUpAll(() async {
    s = await HaosStrings.load('zh');
  });

  group('estimateTileCellHeight（行高自适应估算）', () {
    test('短名称无状态行 → 不超过基准下限（96）', () {
      final card = HaosCard(id: 'c', type: 'tile')..title = '灯';
      expect(
        estimateTileCellHeight(card, cellWidth: 90, entity: null),
        lessThanOrEqualTo(96),
      );
    });

    test('长名称两行 + 状态行 → 高于 96 基准（窄格不裁字）', () {
      final card = HaosCard(id: 'c', type: 'tile')
        ..title = '电热水器温度'
        ..showState = true;
      final h = estimateTileCellHeight(card, cellWidth: 90, entity: null);
      expect(h, greaterThan(96), reason: '两行名称+状态行应撑高估算值');
    });

    test('字体放大时估算同步放大', () {
      final card = HaosCard(id: 'c', type: 'tile')
        ..title = '电热水器温度'
        ..showState = true;
      final scaled = estimateTileCellHeight(
        card,
        cellWidth: 90,
        entity: null,
        textScaler: const TextScaler.linear(1.3),
      );
      final normal = estimateTileCellHeight(card, cellWidth: 90, entity: null);
      expect(scaled, greaterThan(normal));
    });

    test('非 tile/button 卡片返回 0（不参与行高估算）', () {
      expect(
        estimateTileCellHeight(
          HaosCard(id: 'c', type: 'entities'),
          cellWidth: 90,
          entity: null,
        ),
        0,
      );
    });
  });

  testWidgets('IconWall 窄格：两行名称+状态行的卡片行高自适应（不裁剪）', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 1200);
    addTearDown(tester.view.reset);

    final view = HaosView(
      id: 'v1',
      title: '我的家',
      // 手动 4 列 → 窄格（约 97px），内容需求超过基准 96。
      columns: 4,
      sections: <HaosSection>[
        HaosSection(
          id: 's1',
          cards: <HaosCard>[
            HaosCard(id: 'c1', type: 'tile')
              ..title = '电热水器温度'
              ..entities = <String>['sensor.hot']
              ..showState = true,
            HaosCard(id: 'c2', type: 'tile')..title = '灯',
          ],
        ),
      ],
    );
    await tester.pumpWidget(_wrap(IconWall(view: view, strings: s)));
    await tester.pump(const Duration(milliseconds: 50));

    final cells = tester
        .widgetList<IconWallCell>(find.byType(IconWallCell))
        .toList();
    expect(cells.length, 2, reason: '两个 1×1 tile 应各渲染一个 IconWallCell');
    for (final cell in cells) {
      final box = tester.renderObject<RenderBox>(
        find.byWidgetPredicate((w) => w == cell),
      );
      expect(
        box.size.height,
        greaterThan(96),
        reason: '同行自适应行高应对齐内容需求（两行名称+状态行）',
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('IconWall 窄格：短名称无状态 → 保持基准 96 不虚高', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 1200);
    addTearDown(tester.view.reset);

    final view = HaosView(
      id: 'v2',
      title: '我的家',
      columns: 4,
      sections: <HaosSection>[
        HaosSection(
          id: 's1',
          cards: <HaosCard>[HaosCard(id: 'c1', type: 'tile')..title = '灯'],
        ),
      ],
    );
    await tester.pumpWidget(_wrap(IconWall(view: view, strings: s)));
    await tester.pump(const Duration(milliseconds: 50));

    final box = tester.renderObject<RenderBox>(find.byType(IconWallCell));
    // cellWidth ≈ (420 - 3*8) / 4 ≈ 97 → 基准行高 max(cellWidth, 96)。
    expect(box.size.height, lessThan(120), reason: '短内容卡片不应被自适应估算显著撑高');
    expect(tester.takeException(), isNull);
  });

  testWidgets('IconWall 开启态：accent 实底 + onAccent 白字，关闭态白底黑字（对齐效果图）', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 1200);
    addTearDown(tester.view.reset);

    HaEntity entity(String id, String state) => HaEntity(
      entityId: id,
      domain: 'light',
      state: state,
      attributes: const <String, dynamic>{},
      lastChanged: '',
      lastUpdated: '',
      name: id,
    );
    final view = HaosView(
      id: 'v1',
      title: '我的家',
      columns: 2,
      sections: <HaosSection>[
        HaosSection(
          id: 's1',
          cards: <HaosCard>[
            HaosCard(id: 'c1', type: 'tile')
              ..title = '主卧灯'
              ..entities = <String>['light.on'],
            HaosCard(id: 'c2', type: 'tile')
              ..title = '客厅灯'
              ..entities = <String>['light.off'],
          ],
        ),
      ],
    );
    final seed = HaosState(
      status: HaosStatus(configured: true, connected: true, state: 'connected'),
      entities: <String, HaEntity>{
        'light.on': entity('light.on', 'on'),
        'light.off': entity('light.off', 'off'),
      },
      dashboard: HaosDashboard(views: <HaosView>[view]),
    );
    await tester.pumpWidget(
      _wrap(
        IconWall(view: view, strings: s),
        overrides: <Override>[
          haosControllerProvider.overrideWith(
            () => _SeededHaosController(seed),
          ),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    final colors = MusicFlowColors.light();
    final amber = haosCardColorTokens['amber']!;

    BoxDecoration bgOf(String title) {
      final cell = find.ancestor(
        of: find.text(title),
        matching: find.byType(IconWallCell),
      );
      final container = tester
          .widgetList<Container>(
            find.descendant(of: cell, matching: find.byType(Container)),
          )
          // 外层统一浮起容器不铺底色（color 为 null），取真正有底色的卡片内容层。
          .firstWhere(
            (c) => c.decoration is BoxDecoration &&
                (c.decoration! as BoxDecoration).color != null,
          );
      return container.decoration! as BoxDecoration;
    }

    // 开启态：accent 实底 + 白色文字。
    final onBg = bgOf('主卧灯');
    expect(onBg.color, amber, reason: '开启态应为 accent 实底填充');
    expect(
      tester.widget<Text>(find.text('主卧灯')).style!.color,
      colors.onAccent,
      reason: '开启态名称应使用 onAccent（白）',
    );

    // 关闭态：白底（raised）+ 黑字（ink）。
    final offBg = bgOf('客厅灯');
    expect(offBg.color, colors.raised, reason: '关闭态应保持 raised 白底');
    expect(
      tester.widget<Text>(find.text('客厅灯')).style!.color,
      colors.ink,
      reason: '关闭态名称应使用 ink（黑）',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏工具栏：更多按钮与视图页签同行（不换行到第二行）', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 900);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_wrap(const HaosPage()));
    await tester.pumpAndSettle();

    final tab = find.text('我的家');
    expect(tab, findsOneWidget, reason: '视图页签应渲染');
    final more = find.byTooltip(s.t('haos.header.more'));
    expect(more, findsOneWidget, reason: '「更多」按钮应渲染');

    final tabCenter = tester.getCenter(tab);
    final moreCenter = tester.getCenter(more);
    expect(
      (tabCenter.dy - moreCenter.dy).abs(),
      lessThan(10),
      reason: '窄屏下「更多」按钮应与视图页签在同一行',
    );
  });

  testWidgets('HAOS 品牌图标渲染 HA 官方 logo 字形并跟随 IconTheme 主题色', (tester) async {
    const themeColor = Color(0xFF123456);
    await tester.pumpWidget(
      _wrap(
        IconTheme(
          data: const IconThemeData(color: themeColor, size: 24),
          child: const SizedBox(
            width: 40,
            height: 40,
            child: Center(child: HaosBrandIcon(size: 24)),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 30));
    final icon = tester.widget<HaosIcon>(
      find.byWidgetPredicate(
        (w) => w is HaosIcon && w.name == HaosBrandIcon.brandIconRef,
      ),
    );
    expect(icon.size, 24);
    // 颜色跟随环境 IconTheme（与其他按钮同一套主题颜色），而非品牌蓝。
    expect(icon.color, themeColor);
    expect(tester.takeException(), isNull);
  });

  test('haosControllerProvider 为 keep-alive（不再 autoDispose）', () {
    final container = ProviderContainer(
      overrides: <Override>[
        haosApiProvider.overrideWithValue(_FakeHaosApi()),
        activeLibraryProvider.overrideWithValue(null),
      ],
    );
    addTearDown(container.dispose);
    final n1 = container.read(haosControllerProvider.notifier);
    final n2 = container.read(haosControllerProvider.notifier);
    expect(n1, same(n2), reason: '无监听者也应保留同一实例（后台常驻连接）');
  });

  test('load 重入保护：并发调用只触发一次拉取', () {
    final api = _FakeHaosApi();
    var dashCalls = 0;
    final countingApi = _CountingApi(api, () => dashCalls++);
    final container = ProviderContainer(
      overrides: <Override>[
        haosApiProvider.overrideWithValue(countingApi),
        activeLibraryProvider.overrideWithValue(null),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(haosControllerProvider.notifier);
    // 两个并发 load：重入保护应合并为一次。
    // ignore: discarded_futures
    notifier.load();
    // ignore: discarded_futures
    notifier.load();
    expect(dashCalls, 1, reason: '并发 load 应被重入保护合并');
  });
}

/// 预置实体状态的控制器：跳过基类 build 的连接/拉取逻辑，纯渲染测试用。
class _SeededHaosController extends HaosController {
  _SeededHaosController(this._seed);

  final HaosState _seed;

  @override
  HaosState build() => _seed;
}

/// 计数包装 API：统计 fetchDashboard 实际调用次数。
class _CountingApi extends HaosApi {
  _CountingApi(this._inner, this._onDash)
    : super(SubsonicApiClient(dio: Dio()));

  final HaosApi _inner;
  final void Function() _onDash;

  @override
  Future<HaosStatus> fetchStatus() => _inner.fetchStatus();

  @override
  Future<HaosDashboardResponse> fetchDashboard() {
    _onDash();
    return _inner.fetchDashboard();
  }
}
