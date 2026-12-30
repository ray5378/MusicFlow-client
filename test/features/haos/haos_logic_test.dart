import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/features/haos/logic/entity_filter.dart';
import 'package:musicflow_client/features/haos/logic/haos_strings.dart';
import 'package:musicflow_client/features/haos/logic/icon_wall.dart';
import 'package:musicflow_client/features/haos/logic/save_queue.dart';
import 'package:musicflow_client/features/haos/models/haos_models.dart';

HaEntity _entity(
  String id, {
  String? name,
  String state = 'off',
  String? areaId,
  bool hidden = false,
  bool disabled = false,
}) {
  final domain = id.contains('.') ? id.substring(0, id.indexOf('.')) : '';
  return HaEntity(
    entityId: id,
    domain: domain,
    state: state,
    attributes: const <String, dynamic>{},
    lastChanged: '',
    lastUpdated: '',
    name: name ?? id,
    areaId: areaId,
    hidden: hidden,
    disabled: disabled,
  );
}

void main() {
  group('HaosStrings', () {
    final s = HaosStrings(const <String, String>{
      'title': 'HAOS',
      'connection.connectedVersion': '已连接 HA {version}',
    });

    test('accepts both prefixed and bare keys', () {
      expect(s.t('haos.title'), 'HAOS');
      expect(s.t('title'), 'HAOS');
      expect(s.has('haos.title'), isTrue);
      expect(s.has('haos.missing'), isFalse);
    });

    test('replaces {param} placeholders', () {
      expect(
        s.t('haos.connection.connectedVersion', {'version': '2025.1'}),
        '已连接 HA 2025.1',
      );
    });

    test('unknown key falls back to key itself', () {
      expect(s.t('haos.nope'), 'haos.nope');
    });

    test('normalizeLang', () {
      expect(HaosStrings.normalizeLang('en_US'), 'en');
      expect(HaosStrings.normalizeLang('zh'), 'zh');
      expect(HaosStrings.normalizeLang(null), 'zh');
    });
  });

  group('filterEntities', () {
    final entities = <HaEntity>[
      _entity('light.kitchen', name: '厨房灯', areaId: 'a1'),
      _entity('switch.pc', name: '电脑插座', areaId: 'a2'),
      _entity('sensor.temp', name: '温度', areaId: 'a1'),
      _entity('light.hidden', name: '隐藏灯', hidden: true, areaId: 'a1'),
    ];
    final areas = <HaArea>[
      HaArea(areaId: 'a1', name: '客厅'),
      HaArea(areaId: 'a2', name: '书房'),
      HaArea(areaId: 'a3', name: '空房间'),
    ];

    test('hides hidden/disabled unless requested', () {
      final visible = filterEntities(
        entities,
        areas,
        const HaosEntityFilterOptions(),
      );
      expect(visible.map((e) => e.entityId), isNot(contains('light.hidden')));
      final all = filterEntities(
        entities,
        areas,
        const HaosEntityFilterOptions(showHiddenDisabled: true),
      );
      expect(all.length, entities.length);
    });

    test('filters by domain, area and query (name / id / area name)', () {
      expect(
        filterEntities(
          entities,
          areas,
          const HaosEntityFilterOptions(domain: 'light'),
        ).map((e) => e.entityId),
        <String>['light.kitchen'],
      );
      expect(
        filterEntities(
          entities,
          areas,
          const HaosEntityFilterOptions(area: 'a2'),
        ).map((e) => e.entityId),
        <String>['switch.pc'],
      );
      expect(
        filterEntities(
          entities,
          areas,
          const HaosEntityFilterOptions(query: '客厅'),
        ).map((e) => e.entityId),
        <String>['light.kitchen', 'sensor.temp'],
      );
      expect(
        filterEntities(
          entities,
          areas,
          const HaosEntityFilterOptions(query: 'pc'),
        ).map((e) => e.entityId),
        <String>['switch.pc'],
      );
    });

    test('unassigned area matches entities without areaId', () {
      final list = <HaEntity>[_entity('light.x', name: '未分配灯')];
      final result = filterEntities(
        list,
        areas,
        const HaosEntityFilterOptions(area: unassignedArea),
      );
      expect(result.map((e) => e.entityId), <String>['light.x']);
    });

    test('lists available domains and used areas only', () {
      expect(
        listAvailableDomains(entities, false),
        <String>['light', 'sensor', 'switch'],
      );
      expect(
        // 结果按区域名称排序（书 < 客）。
        listAvailableAreas(entities, areas).map((a) => a.areaId),
        <String>['a2', 'a1'],
      );
    });
  });

  group('icon wall layout', () {
    test('desktop layout fits 2 sections within wrapper width', () {
      final layout = resolveIconWallSectionsLayout(1280, 2);
      expect(layout.perRow, 2);
      expect(layout.gap, 32);
      expect(layout.wrapperWidth, 1032);
      expect(layout.blockWidth, 500);
      expect(layout.columns, greaterThanOrEqualTo(1));
      expect(layout.cellWidth, greaterThan(0));
    });

    test('narrow layout stacks sections with compact gap', () {
      final layout = resolveIconWallSectionsLayout(375, 2);
      expect(layout.perRow, 1);
      expect(layout.gap, 8);
      expect(layout.wrapperWidth, 375);
      expect(layout.blockWidth, 375);
    });

    test('manual columns override auto columns', () {
      final auto = resolveIconWallSectionsLayout(1200, 1);
      final manual = resolveIconWallSectionsLayout(1200, 1, 4);
      expect(manual.columns, 4);
      expect(manual.columns, isNot(auto.columns));
    });

    test('spans by card type', () {
      final tile = HaosCard(id: 'c1', type: 'tile');
      final camera = HaosCard(id: 'c2', type: 'camera');
      final heading = HaosCard(id: 'c3', type: 'heading');
      final grid = HaosCard(id: 'c4', type: 'grid');
      expect(iconWallSpan(tile, 3).colSpan, 1);
      expect(iconWallSpan(tile, 3).fullRow, isFalse);
      expect(iconWallSpan(camera, 3).colSpan, 2);
      expect(iconWallSpan(camera, 3).rowSpan, 2);
      expect(iconWallSpan(camera, 1).fullRow, isTrue);
      expect(iconWallSpan(camera, 1).rowSpan, 2);
      expect(iconWallSpan(heading, 3).fullRow, isTrue);
      expect(iconWallSpan(grid, 3).fullRow, isTrue);
    });

    test('section and card reorder helpers', () {
      final a = HaosSection(
        id: 's1',
        cards: <HaosCard>[
          HaosCard(id: 'c1', type: 'tile'),
          HaosCard(id: 'c2', type: 'tile'),
        ],
      );
      final b = HaosSection(
        id: 's2',
        cards: <HaosCard>[HaosCard(id: 'c3', type: 'tile')],
      );
      final sections = <HaosSection>[a, b];
      expect(
        moveSection(sections, 's1', 1).map((s) => s.id),
        <String>['s2', 's1'],
      );
      expect(moveSection(sections, 's1', -1).map((s) => s.id), [
        's1',
        's2',
      ]);
      expect(
        clearSection(sections, 's1').first.cards,
        isEmpty,
      );
      expect(
        deleteSection(sections, 's1').map((s) => s.id),
        <String>['s2'],
      );
      expect(
        reorderSectionCards(sections, 's1', 0, 1).first.cards.map((c) => c.id),
        <String>['c2', 'c1'],
      );
      final moved = moveCardToSection(sections, 'c1', 's1', 's2', 0);
      expect(moved[0].cards.map((c) => c.id), <String>['c2']);
      expect(moved[1].cards.map((c) => c.id), <String>['c1', 'c3']);
    });

    test('cloneCardWithNewIds regenerates grid children ids', () {
      final child = HaosCard(id: 'c1', type: 'tile')..entities = <String>['light.a'];
      final grid = HaosCard(id: 'g1', type: 'grid')
        ..columns = 3
        ..square = true
        ..cards = <HaosCard>[child];
      final clone = cloneCardWithNewIds(grid);
      expect(clone.id, isNot('g1'));
      expect(clone.type, 'grid');
      expect(clone.columns, 3);
      expect(clone.square, isTrue);
      expect(clone.cards!.length, 1);
      expect(clone.cards!.first.id, isNot('c1'));
      expect(clone.cards!.first.entities, <String>['light.a']);
    });
  });

  group('HaosCard json', () {
    test('grid cards keep only grid fields', () {
      final grid = HaosCard(id: 'g1', type: 'grid')
        ..title = 'ignored'
        ..entities = <String>['light.a']
        ..columns = 6
        ..square = false
        ..cards = <HaosCard>[
          HaosCard(id: 'c1', type: 'tile')..entities = <String>['light.a'],
        ];
      final json = grid.toJson();
      expect(json.containsKey('title'), isFalse);
      expect(json.containsKey('entities'), isFalse);
      expect(json['columns'], 6);
      expect(json['square'], false);
      expect((json['cards'] as List).length, 1);
      final back = HaosCard.fromJson(json)!;
      expect(back.columns, 6);
      expect(back.square, false);
      expect(back.cards!.single.id, 'c1');
    });

    test('iconHeight clamps out-of-range values on parse', () {
      final ok = HaosCard.fromJson(<String, dynamic>{
        'id': 'c1',
        'type': 'tile',
        'iconHeight': 64,
      })!;
      expect(ok.iconHeight, 64);
      final bad = HaosCard.fromJson(<String, dynamic>{
        'id': 'c2',
        'type': 'tile',
        'iconHeight': 999,
      })!;
      expect(bad.iconHeight, isNull);
    });
  });

  group('SaveQueue', () {
    test('debounces schedule and emits saving then saved with new version', () {
      fakeAsync((async) {
        final events = <SaveState>[];
        final versions = <int>[];
        var calls = 0;
        final queue = SaveQueue(
          getVersion: () => 1,
          getDashboard: () => HaosDashboard(),
          save: (payload) async {
            calls += 1;
            return const SaveOutcome.ok(2);
          },
          onState: (e) => events.add(e.state),
          onVersion: versions.add,
        );
        queue.schedule();
        async.elapse(const Duration(milliseconds: 299));
        expect(calls, 0);
        async.elapse(const Duration(milliseconds: 1));
        async.flushMicrotasks();
        expect(calls, 1);
        expect(events, <SaveState>[SaveState.saving, SaveState.saved]);
        expect(versions, <int>[2]);
        queue.dispose();
      });
    });

    test('conflict blocks further saves until reset', () {
      fakeAsync((async) {
        final events = <SaveEvent>[];
        var calls = 0;
        final queue = SaveQueue(
          getVersion: () => 3,
          getDashboard: () => HaosDashboard(),
          save: (payload) async {
            calls += 1;
            return const SaveOutcome.conflict(9);
          },
          onState: events.add,
        );
        queue.schedule();
        async.elapse(const Duration(milliseconds: 300));
        async.flushMicrotasks();
        expect(calls, 1);
        expect(queue.isBlocked, isTrue);
        expect(events.last.conflict, isTrue);
        expect(events.last.currentVersion, 9);
        queue.schedule();
        async.elapse(const Duration(milliseconds: 300));
        async.flushMicrotasks();
        expect(calls, 1);
        queue.reset();
        expect(queue.isBlocked, isFalse);
        queue.dispose();
      });
    });

    test('error keeps pending for manual retry', () {
      fakeAsync((async) {
        var fail = true;
        var calls = 0;
        final states = <SaveState>[];
        final queue = SaveQueue(
          getVersion: () => 1,
          getDashboard: () => HaosDashboard(),
          save: (payload) async {
            calls += 1;
            if (fail) return const SaveOutcome.error('boom');
            return const SaveOutcome.ok(2);
          },
          onState: (e) => states.add(e.state),
        );
        queue.retry();
        async.flushMicrotasks();
        expect(calls, 1);
        expect(states.last, SaveState.error);
        fail = false;
        queue.retry();
        async.flushMicrotasks();
        expect(calls, 2);
        expect(states.last, SaveState.saved);
        queue.dispose();
      });
    });
  });
}
