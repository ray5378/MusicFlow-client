/// HAOS 全弹窗冒烟 CI：逐个真实打开 HAOS 模块的所有弹层，断言「内容真实渲染」
/// 而不是只剩 ModalBarrier 全屏阴影。
///
/// 背景：实体选择器曾因「Column(mainAxisSize.min) + 无限高度约束下的 Flexible」
/// 布局炸裂，弹窗内容整体渲染失败、只剩全屏阴影，编辑流程卡死。任何弹层出现
/// 同类布局炸弹（或构建异常）都会在本测试中以失败暴露，作为 CI 守卫。
import 'dart:async' show unawaited;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/data/sources/subsonic_api_client.dart';
import 'package:musicflow_client/features/haos/api/haos_api.dart';
import 'package:musicflow_client/features/haos/logic/haos_strings.dart';
import 'package:musicflow_client/features/haos/models/haos_models.dart';
import 'package:musicflow_client/features/haos/state/haos_controller.dart';
import 'package:musicflow_client/features/haos/widgets/add_card_dialog.dart';
import 'package:musicflow_client/features/haos/widgets/entity_picker.dart';
import 'package:musicflow_client/features/haos/widgets/grid_card_dialog.dart';
import 'package:musicflow_client/features/haos/widgets/ha_card_dialog.dart';
import 'package:musicflow_client/features/haos/widgets/haos_connection_dialog.dart';
import 'package:musicflow_client/features/haos/widgets/haos_ui.dart';
import 'package:musicflow_client/features/haos/widgets/icon_picker.dart';
import 'package:musicflow_client/features/haos/widgets/icon_wall.dart';
import 'package:musicflow_client/features/haos/widgets/view_dialogs.dart';

/// 最小假 API：不触网；仪表板含两个视图（用于移动/设置弹窗）。
class _FakeHaosApi extends HaosApi {
  _FakeHaosApi() : super(SubsonicApiClient(dio: Dio()));

  @override
  Future<HaosStatus> fetchStatus() async =>
      HaosStatus(configured: true, connected: true, state: 'connected');

  @override
  Future<HaosDashboardResponse> fetchDashboard() async {
    HaosView view(String id) => HaosView(
      id: id,
      title: '视图$id',
      sections: <HaosSection>[
        HaosSection(
          id: 'sec-$id',
          cards: <HaosCard>[
            HaosCard(id: 'card-$id-1', type: 'tile'),
            HaosCard(id: 'card-$id-2', type: 'entities'),
          ],
        ),
      ],
    );
    return HaosDashboardResponse(
      version: 7,
      dashboard: HaosDashboard(views: <HaosView>[view('a'), view('b')]),
    );
  }
}

/// 编辑态墙宿主：镜像 haos_page 的删除交互（菜单 → 确认框 → 本地删除）。
class _EditWallHost extends StatefulWidget {
  const _EditWallHost({required this.strings, required this.initialView});

  final HaosStrings strings;
  final HaosView initialView;

  @override
  State<_EditWallHost> createState() => _EditWallHostState();
}

class _EditWallHostState extends State<_EditWallHost> {
  late HaosView _view;

  HaosStrings get s => widget.strings;

  @override
  void initState() {
    super.initState();
    _view = widget.initialView;
  }

  Future<void> _confirmDelete(HaosCard card) async {
    final ok = await haosConfirm(
      context,
      title: s.t('haos.editor.deleteCard'),
      message: s.t('haos.editor.deleteConfirm'),
      confirmLabel: s.t('haos.editor.delete'),
      cancelLabel: s.t('haos.editor.cancel'),
      destructive: true,
    );
    if (!ok) return;
    setState(() {
      for (final sec in _view.sections) {
        sec.cards.removeWhere((c) => c.id == card.id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IconWall(
        view: _view,
        strings: s,
        editing: true,
        onEditCard: (_) {},
        onDeleteCard: (card) => unawaited(_confirmDelete(card)),
        onDuplicateCard: (_) {},
        onAddCard: (_) {},
      ),
    );
  }
}

void main() {
  late HaosStrings s;

  setUpAll(() async {
    s = await HaosStrings.load('zh');
  });

  /// 泵起 ProviderScope + Material 主题 + 分支导航器页面，返回页面上下文。
  Future<BuildContext> _pumpApp(WidgetTester tester, Widget page) async {
    late BuildContext pageCtx;
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          haosApiProvider.overrideWithValue(_FakeHaosApi()),
        ],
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
                return page;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return pageCtx;
  }

  /// 通过 controller.load() 注入假仪表板状态（两个视图）。
  Future<void> _loadFakeDashboard(
    WidgetTester tester,
    BuildContext pageCtx,
  ) async {
    final container = ProviderScope.containerOf(pageCtx, listen: false);
    final notifier = container.read(haosControllerProvider.notifier);
    unawaited(notifier.load());
    await tester.pumpAndSettle();
  }

  testWidgets('删除卡片全流程：编辑覆盖层菜单 → 确认框渲染 → 确认后卡片移除', (tester) async {
    final view = HaosView(
      id: 'v1',
      title: '我的家',
      sections: <HaosSection>[
        HaosSection(
          id: 's1',
          cards: <HaosCard>[HaosCard(id: 'c1', type: 'tile')],
        ),
      ],
    );
    await _pumpApp(tester, _EditWallHost(strings: s, initialView: view));

    // 编辑态卡片覆盖层的「更多操作」按钮。
    final moreBtn = find.byTooltip(s.t('haos.wall.more'));
    expect(moreBtn, findsOneWidget, reason: '编辑态卡片应显示更多操作按钮');
    await tester.tap(moreBtn);
    await tester.pumpAndSettle();

    // 弹出菜单内容真实渲染。
    final deleteItem = find.text(s.t('haos.editor.deleteCard'));
    expect(deleteItem, findsOneWidget, reason: '弹出菜单应渲染出「删除卡片」项');
    await tester.tap(deleteItem);
    await tester.pumpAndSettle();

    // 确认框内容真实渲染（而非只剩阴影）。
    expect(
      find.text(s.t('haos.editor.deleteConfirm')),
      findsOneWidget,
      reason: '删除确认框应渲染出确认文案',
    );

    // 点确认 → 卡片移除（弹层干净关闭，无残留遮罩）。
    await tester.tap(find.text(s.t('haos.editor.delete')));
    await tester.pumpAndSettle();
    expect(
      find.byTooltip(s.t('haos.wall.more')),
      findsNothing,
      reason: '删除后卡片覆盖层应消失',
    );
  });

  testWidgets('haosConfirm 确认框（destructive）渲染', (tester) async {
    final ctx = await _pumpApp(tester, const Scaffold(body: SizedBox()));
    unawaited(
      haosConfirm(
        ctx,
        title: '标题A',
        message: '内容B',
        confirmLabel: '确定X',
        cancelLabel: '取消Y',
        destructive: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('标题A'), findsOneWidget);
    expect(find.text('内容B'), findsOneWidget);
    await tester.tap(find.text('取消Y'));
    await tester.pumpAndSettle();
    expect(find.text('内容B'), findsNothing);
  });

  testWidgets('添加卡片弹窗 + 实体选择器渲染', (tester) async {
    final ctx = await _pumpApp(tester, const Scaffold(body: SizedBox()));
    unawaited(showHaosAddCardDialog(ctx, strings: s));
    await tester.pumpAndSettle();
    expect(
      find.text(s.t('haos.wall.pickCardTitle')),
      findsOneWidget,
      reason: '添加卡片弹窗应渲染标题',
    );

    await tester.tap(find.text(s.t('haos.editor.pickEntity')));
    await tester.pumpAndSettle();
    expect(
      find.text(s.t('haos.picker.searchPlaceholder')),
      findsOneWidget,
      reason: '实体选择器应渲染搜索框',
    );
  });

  testWidgets('卡片编辑弹窗（tile）渲染', (tester) async {
    final ctx = await _pumpApp(tester, const Scaffold(body: SizedBox()));
    unawaited(showHaCardDialog(ctx, strings: s, edit: false, cardType: 'tile'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(s.t('haos.cards.tile')),
      findsWidgets,
      reason: '卡片编辑弹窗应渲染标题（含卡片类型名）',
    );
    expect(
      find.text(s.t('haos.editor.pickEntity')),
      findsWidgets,
      reason: '卡片编辑弹窗应渲染选择实体入口',
    );
  });

  testWidgets('网格卡片编辑弹窗渲染', (tester) async {
    final ctx = await _pumpApp(tester, const Scaffold(body: SizedBox()));
    unawaited(showGridCardDialog(ctx, strings: s, edit: false));
    await tester.pumpAndSettle();
    expect(
      find.text(s.t('haos.wall.gridConfigTitle')),
      findsOneWidget,
      reason: '网格卡片弹窗应渲染标题',
    );
  });

  testWidgets('图标选择器渲染', (tester) async {
    final ctx = await _pumpApp(tester, const Scaffold(body: SizedBox()));
    unawaited(showHaosIconPicker(ctx, strings: s));
    // 图标注册表加载期间有持续动画（加载圈），不能用 pumpAndSettle（会超时）；
    // 用有界 pump 断言弹窗骨架（标题/框架）真实渲染即可。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.text(s.t('haos.icon.title')),
      findsOneWidget,
      reason: '图标选择器应渲染标题',
    );
  });

  testWidgets('HA 连接设置弹窗渲染', (tester) async {
    final ctx = await _pumpApp(tester, const Scaffold(body: SizedBox()));
    unawaited(showHaosConnectionDialog(ctx, strings: s));
    await tester.pumpAndSettle();
    expect(
      find.text(s.t('haos.connection.settings')),
      findsOneWidget,
      reason: '连接设置弹窗应渲染标题',
    );
  });

  testWidgets('移动到视图弹窗渲染（含其它视图）', (tester) async {
    final ctx = await _pumpApp(tester, const Scaffold(body: SizedBox()));
    await _loadFakeDashboard(tester, ctx);
    unawaited(
      showHaosMoveToViewDialog(
        ctx,
        strings: s,
        card: HaosCard(id: 'card-a-1', type: 'tile'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(s.t('haos.wall.moveToView')),
      findsOneWidget,
      reason: '移动到视图弹窗应渲染标题',
    );
  });

  testWidgets('视图设置弹窗渲染', (tester) async {
    final ctx = await _pumpApp(tester, const Scaffold(body: SizedBox()));
    await _loadFakeDashboard(tester, ctx);
    unawaited(showHaosViewSettingsDialog(ctx, strings: s));
    await tester.pumpAndSettle();
    expect(
      find.text(s.t('haos.views.settings')),
      findsOneWidget,
      reason: '视图设置弹窗应渲染标题',
    );
  });
}
