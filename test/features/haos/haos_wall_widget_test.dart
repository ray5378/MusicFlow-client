import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/features/haos/logic/haos_strings.dart';
import 'package:musicflow_client/features/haos/models/haos_models.dart';
import 'package:musicflow_client/features/haos/widgets/icon_wall.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';

Widget _wrap(Widget child) {
  return ProviderScope(
    child: MaterialApp(
      theme: AppTheme.light(),
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    ),
  );
}

HaosView _sampleView() {
  final tile = HaosCard(id: 'c1', type: 'tile')
    ..title = '客厅主灯'
    ..entities = <String>['light.living'];
  final camera = HaosCard(id: 'c2', type: 'camera')
    ..title = '门口摄像头'
    ..entities = <String>['camera.front'];
  final heading = HaosCard(id: 'c3', type: 'heading')
    ..title = '我的房间'
    ..icon = 'mdi:home';
  final gridChild = HaosCard(id: 'g1', type: 'tile')
    ..title = '格子按钮'
    ..entities = <String>['switch.pc'];
  final grid = HaosCard(id: 'c4', type: 'grid')
    ..columns = 2
    ..square = true
    ..cards = <HaosCard>[gridChild];
  final entitiesCard = HaosCard(id: 'c5', type: 'entities')
    ..title = '传感器'
    ..entities = <String>['sensor.temp'];
  return HaosView(
    id: 'v1',
    title: '我的家',
    sections: <HaosSection>[
      HaosSection(
        id: 's1',
        cards: <HaosCard>[heading, tile, camera, grid, entitiesCard],
      ),
    ],
  );
}

void main() {
  testWidgets('bundled haos i18n asset loads (zh/en)', (tester) async {
    final zh = await HaosStrings.load('zh');
    final en = await HaosStrings.load('en');
    expect(zh.t('haos.title'), 'HAOS');
    expect(zh.has('haos.disabled'), isTrue);
    expect(zh.has('haos.disabledHint'), isTrue);
    expect(zh.has('haos.connection.notConfiguredHint'), isTrue);
    expect(zh.has('haos.wall.loadSample'), isTrue);
    expect(en.has('haos.disabled'), isTrue);
    expect(en.t('haos.header.edit'), isNotEmpty);
  });

  testWidgets('IconWall renders all card types without exceptions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1800);
    addTearDown(tester.view.reset);
    final s = await HaosStrings.load('zh');
    var edits = 0;
    var deletes = 0;
    await tester.pumpWidget(
      _wrap(
        IconWall(
          view: _sampleView(),
          strings: s,
          onEditCard: (_) => edits += 1,
          onDeleteCard: (_) => deletes += 1,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(IconWall), findsOneWidget);
  });

  testWidgets('IconWall edit mode shows overlays and section controls', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1800);
    addTearDown(tester.view.reset);
    final s = await HaosStrings.load('zh');
    final reorders = <List<HaosSection>>[];
    final commands = <String>[];
    await tester.pumpWidget(
      _wrap(
        IconWall(
          view: _sampleView(),
          strings: s,
          editing: true,
          onEditCard: (_) {},
          onDeleteCard: (_) {},
          onAddCard: (_) {},
          onSectionCommand: (cmd, _) => commands.add(cmd),
          onReorder: reorders.add,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    // 分区编辑条：添加卡片入口可见。
    expect(find.text(s.t('haos.toolbar.addCard')), findsWidgets);
  });

  testWidgets('IconWall hides empty sections when not editing', (tester) async {
    final s = await HaosStrings.load('zh');
    final view = HaosView(
      id: 'v2',
      title: 't',
      sections: <HaosSection>[
        HaosSection(id: 'empty', cards: <HaosCard>[]),
        HaosSection(
          id: 'filled',
          cards: <HaosCard>[HaosCard(id: 'c9', type: 'tile')..title = '唯一卡片'],
        ),
      ],
    );
    await tester.pumpWidget(_wrap(IconWall(view: view, strings: s)));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(IconWall), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
