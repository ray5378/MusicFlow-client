// HAOS 本地缓存回归测试：
// 1) 缓存只含仪表板配置 + 实体静态元数据，绝不缓存实体实时状态（state/可变 attributes）；
// 2) 冷启动先用缓存渲染首屏：占位实体 state 为空 → 显示「刷新中」、显示自定义命名、
//    禁用点击控制；网络刷新到达后替换为实时数据并写回缓存；
// 3) 服务端停用（403 HAOS_DISABLED）、切换媒体库、登出时清空缓存。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/core/utils/server_url_security.dart';
import 'package:musicflow_client/data/models/music_library.dart';
import 'package:musicflow_client/data/models/server_address.dart';
import 'package:musicflow_client/data/sources/json_file_store.dart';
import 'package:musicflow_client/data/sources/subsonic_api_client.dart';
import 'package:musicflow_client/features/haos/api/haos_api.dart';
import 'package:musicflow_client/features/haos/logic/haos_cache.dart';
import 'package:musicflow_client/features/haos/logic/haos_format.dart';
import 'package:musicflow_client/features/haos/logic/haos_strings.dart';
import 'package:musicflow_client/features/haos/logic/icon_map.dart';
import 'package:musicflow_client/features/haos/models/haos_models.dart';
import 'package:musicflow_client/features/haos/state/haos_controller.dart';
import 'package:musicflow_client/features/haos/widgets/entity_control.dart';
import 'package:musicflow_client/features/haos/widgets/haos_cards.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/api/api_provider.dart';
import 'package:musicflow_client/providers/library/library_provider.dart';

const String _server = 'http://haos.test.local:46400';

class _FakeApi extends HaosApi {
  _FakeApi() : super(SubsonicApiClient(dio: Dio()));

  Completer<HaosStatus>? statusCompleter;
  Completer<HaosDashboardResponse>? dashCompleter;
  HaosStatus status = HaosStatus(
    configured: true,
    connected: true,
    state: 'connected',
  );
  HaosDashboardResponse dash = HaosDashboardResponse(
    version: 1,
    dashboard: HaosDashboard(),
  );
  Object? fetchError;
  Object? statusError;
  int dashCalls = 0;
  int statusCalls = 0;

  @override
  Future<HaosStatus> fetchStatus() async {
    statusCalls++;
    if (statusError != null) throw statusError!;
    final c = statusCompleter;
    if (c != null) return c.future;
    return status;
  }

  @override
  Future<HaosDashboardResponse> fetchDashboard() async {
    dashCalls++;
    if (fetchError != null) throw fetchError!;
    final c = dashCompleter;
    if (c != null) return c.future;
    return dash;
  }

  @override
  Future<int> putDashboard(int baseVersion, HaosDashboard dashboard) async =>
      baseVersion + 1;

  @override
  Future<void> postEntityAction(
    String entityId,
    String action, [
    dynamic value,
  ]) async {}

  @override
  Future<void> postReconnect() async {}
}

MusicLibrary _lib(String id) => MusicLibrary(
  id: id,
  name: '库 $id',
  isActive: true,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

ServerAddress _addr(String libId) => ServerAddress(
  id: 'addr-$libId',
  libraryId: libId,
  label: '测试地址',
  url: _server,
  priority: 0,
);

HaosDashboard _dashboard({
  required String viewTitle,
  required String cardId,
  String entityId = 'light.x',
}) {
  final view = HaosView(
    id: 'v1',
    title: viewTitle,
    sections: <HaosSection>[
      HaosSection(
        id: 's1',
        cards: <HaosCard>[
          HaosCard(id: cardId, type: 'tile')..entities = <String>[entityId],
        ],
      ),
    ],
  );
  return HaosDashboard(
    views: <HaosView>[view],
    entityOverrides: <String, HaosOverride>{
      entityId: HaosOverride(name: '我的自定义灯'),
    },
  );
}

HaosCacheData _cache({
  String server = _server,
  String libraryId = 'lib-1',
  int version = 7,
  String viewTitle = 'v-cache',
  String cardId = 'c-cache',
}) {
  return HaosCacheData(
    server: normalizeServerBaseUrl(server),
    libraryId: libraryId,
    version: version,
    dashboard: _dashboard(viewTitle: viewTitle, cardId: cardId),
    areas: <HaArea>[HaArea(areaId: 'a1', name: '客厅')],
    entities: <HaosEntityMeta>[
      HaosEntityMeta(
        entityId: 'light.x',
        domain: 'light',
        name: '原始灯名',
        areaId: 'a1',
        areaName: '客厅',
        attributes: const <String, dynamic>{
          'device_class': 'x',
          'icon': 'mdi:lamp',
        },
      ),
    ],
  );
}

Future<void> _waitUntil(bool Function() cond, {String reason = ''}) async {
  final sw = Stopwatch()..start();
  while (!cond()) {
    if (sw.elapsedMilliseconds > 4000) {
      fail('waitUntil timeout: $reason');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

late Directory _tmpDir;

ProviderContainer _makeContainer({
  required _FakeApi api,
  MusicLibrary? library,
  StateProvider<MusicLibrary?>? libState,
}) {
  final container = ProviderContainer(
    overrides: <Override>[
      haosApiProvider.overrideWithValue(api),
      if (libState != null)
        activeLibraryProvider.overrideWith((ref) => ref.watch(libState))
      else
        activeLibraryProvider.overrideWithValue(library),
      activeAddressProvider.overrideWith(
        (ref) => _addr(library?.id ?? 'lib-1'),
      ),
    ],
  );
  container.listen(haosControllerProvider, (_, _) {});
  return container;
}

/// 预置控制器状态的渲染测试替身（跳过基类连接逻辑）。
class _SeededController extends HaosController {
  _SeededController(this._seed);

  final HaosState _seed;

  @override
  HaosState build() => _seed;
}

Widget _wrap(Widget child, {required HaosState seed}) {
  return ProviderScope(
    // 每次 pump 用独立 key 强制重建 ProviderScope/容器，避免复用旧
    // ProviderElement 导致 override 的种子状态不生效。
    key: ValueKey<HaosState>(seed),
    overrides: <Override>[
      haosControllerProvider.overrideWith(() => _SeededController(seed)),
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
}

void main() {
  setUp(() {
    _tmpDir = Directory.systemTemp.createTempSync('haos_cache_test');
    JsonFileStore.instance.debugDirectory = _tmpDir;
  });

  tearDown(() async {
    JsonFileStore.instance.debugDirectory = null;
    try {
      if (_tmpDir.existsSync()) _tmpDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('缓存模型（HaosEntityMeta / HaosCacheData）', () {
    test('实体元数据只保留展示白名单，绝不包含实时状态与可变属性', () {
      final entity = HaEntity(
        entityId: 'light.x',
        domain: 'light',
        state: 'on',
        attributes: const <String, dynamic>{
          'device_class': 'x',
          'icon': 'mdi:lamp',
          'unit_of_measurement': 'lx',
          'brightness': 200,
          'color_temp_kelvin': 3000,
          'supported_color_modes': <String>['hs'],
        },
        lastChanged: '2026-01-01T00:00:00Z',
        lastUpdated: '2026-01-01T00:00:01Z',
        name: '原始灯名',
      );
      final meta = HaosEntityMeta.fromEntity(entity);
      final raw = meta.toJson();
      expect(raw.containsKey('state'), isFalse, reason: '不得缓存实体实时状态');
      expect(raw.containsKey('lastChanged'), isFalse);
      expect(raw.containsKey('lastUpdated'), isFalse);
      expect(raw['attributes'], <String, dynamic>{
        'device_class': 'x',
        'icon': 'mdi:lamp',
        'unit_of_measurement': 'lx',
      });
      final placeholder = meta.toPlaceholderEntity();
      expect(placeholder.state, isEmpty, reason: '占位实体状态为空串');
      expect(placeholder.name, '原始灯名');
      expect(placeholder.attributes.containsKey('brightness'), isFalse);
      expect(placeholder.attributes.containsKey('color_temp_kelvin'), isFalse);
    });

    test('缓存整体编解码往返；结构版本不匹配/损坏返回 null', () {
      final data = _cache();
      final encoded = data.encode();
      final decoded = HaosCacheData.decode(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.server, normalizeServerBaseUrl(_server));
      expect(decoded.libraryId, 'lib-1');
      expect(decoded.version, 7);
      expect(decoded.dashboard.views.first.title, 'v-cache');
      expect(decoded.areas.single.name, '客厅');
      expect(decoded.entities.single.entityId, 'light.x');
      expect(decoded.entities.single.attributes['icon'], 'mdi:lamp');

      expect(HaosCacheData.decode('not-json'), isNull);
      final doc = jsonDecode(encoded) as Map<String, dynamic>;
      doc['schema'] = haosCacheSchema + 1;
      expect(HaosCacheData.decode(jsonEncode(doc)), isNull);
      doc['schema'] = haosCacheSchema;
      doc['libraryId'] = '';
      expect(HaosCacheData.decode(jsonEncode(doc)), isNull);
    });

    test('占位实体：名称解析用缓存自定义名，状态文案显示「刷新中」', () {
      final strings = HaosStrings(<String, String>{
        'state.pending': '刷新中',
        'state.on': '开',
      });
      final placeholder = HaosEntityMeta(
        entityId: 'light.x',
        domain: 'light',
        name: '原始灯名',
      ).toPlaceholderEntity();
      expect(
        resolveEntityName(
          placeholder,
          entityOverride: HaosOverride(name: '我的自定义灯'),
        ),
        '我的自定义灯',
      );
      expect(
        resolveEntityName(placeholder, row: HaosOverride(name: '行覆盖名')),
        '行覆盖名',
      );
      expect(resolveEntityName(placeholder), '原始灯名');
      expect(formatStateText(placeholder, strings), '刷新中');
      expect(isEntityUnavailable(placeholder), isFalse);
    });
  });

  group('控制器缓存生命周期', () {
    test('冷启动先用缓存渲染首屏（占位状态），网络刷新后替换并写回缓存', () async {
      await HaosCacheStore.write(_cache());
      final api = _FakeApi()
        ..statusCompleter = Completer<HaosStatus>()
        ..dashCompleter = Completer<HaosDashboardResponse>();
      final container = _makeContainer(
        api: api,
        library: _lib('lib-1'),
        libState: null,
      );
      addTearDown(container.dispose);
      // 等待缓存恢复（网络请求仍挂起）
      await _waitUntil(
        () => container.read(haosControllerProvider).loaded,
        reason: '缓存应恢复出首屏',
      );
      var st = container.read(haosControllerProvider);
      expect(st.dashboard.views.first.title, 'v-cache');
      expect(st.version, 7);
      expect(st.statusKnown, isFalse, reason: '连接状态尚未从网络拿到');
      expect(st.entitiesLive, isFalse);
      expect(st.entities['light.x']!.state, isEmpty, reason: '不缓存实体状态');
      expect(st.entities['light.x']!.name, '原始灯名');
      expect(st.areas.single.name, '客厅');
      expect(
        resolveEntityName(
          st.entities['light.x']!,
          entityOverride: st.dashboard.entityOverrides['light.x'],
        ),
        '我的自定义灯',
        reason: '首屏自定义命名来自缓存仪表板覆盖',
      );
      expect(api.dashCalls, 1, reason: '缓存首屏后仍要后台刷新');

      // 网络刷新到达 → 替换并写回缓存
      api.dashCompleter!.complete(
        HaosDashboardResponse(
          version: 9,
          dashboard: _dashboard(viewTitle: 'v-net', cardId: 'c-net'),
        ),
      );
      api.statusCompleter!.complete(
        HaosStatus(configured: true, connected: true, state: 'connected'),
      );
      await _waitUntil(
        () => container.read(haosControllerProvider).version == 9,
        reason: '网络刷新应替换缓存内容',
      );
      st = container.read(haosControllerProvider);
      expect(st.statusKnown, isTrue);
      expect(st.status.connected, isTrue);
      expect(st.dashboard.views.first.title, 'v-net');

      await _waitUntil(() => _cacheVersionOnDisk() == 9, reason: '刷新成功后应写回缓存');
      final cached = await HaosCacheStore.read();
      expect(cached!.version, 9);
      expect(cached.dashboard.views.first.title, 'v-net');
      final raw =
          jsonDecode((await JsonFileStore.instance.readString(haosCacheKey))!)
              as Map<String, dynamic>;
      final ent = (raw['entities'] as List).single as Map<String, dynamic>;
      expect(ent.containsKey('state'), isFalse, reason: '缓存文件不得含实体状态');
      expect(
        (ent['attributes'] as Map?)?.containsKey('brightness') ?? false,
        isFalse,
      );
    });

    test('缓存归属不匹配（服务端/库不同）→ 忽略缓存，不误用旧数据', () async {
      await HaosCacheStore.write(
        _cache(server: 'http://other.server:1234', libraryId: 'lib-1'),
      );
      final api = _FakeApi()
        ..statusCompleter = Completer<HaosStatus>()
        ..dashCompleter = Completer<HaosDashboardResponse>();
      final container = _makeContainer(api: api, library: _lib('lib-1'));
      addTearDown(container.dispose);
      await _waitUntil(() => api.dashCalls == 1, reason: '应走在线加载');
      final st = container.read(haosControllerProvider);
      expect(st.loaded, isFalse, reason: '归属不匹配的缓存不得采用');
      expect(st.dashboard.views, isEmpty);
    });

    test('服务端停用（403 HAOS_DISABLED）→ 清空缓存并显示停用态', () async {
      await HaosCacheStore.write(_cache());
      final api = _FakeApi()
        ..statusError = HaosApiException(
          statusCode: 403,
          code: 'HAOS_DISABLED',
          message: 'HAOS disabled',
        );
      final container = _makeContainer(api: api, library: _lib('lib-1'));
      addTearDown(container.dispose);
      await _waitUntil(
        () => container.read(haosControllerProvider).disabled,
        reason: '应进入停用态',
      );
      final st = container.read(haosControllerProvider);
      expect(st.loaded, isFalse);
      await _waitUntil(() => _cacheRawOnDisk() == null, reason: '停用时清空本地缓存');
    });

    test('切换媒体库：清空旧缓存，按新库重新拉取并写回；登出清空缓存', () async {
      await HaosCacheStore.write(_cache(libraryId: 'lib-1'));
      final api = _FakeApi()
        ..statusCompleter = Completer<HaosStatus>()
        ..dashCompleter = Completer<HaosDashboardResponse>();
      final libState = StateProvider<MusicLibrary?>((ref) => _lib('lib-1'));
      final container = _makeContainer(api: api, libState: libState);
      addTearDown(container.dispose);
      await _waitUntil(
        () => container.read(haosControllerProvider).loaded,
        reason: 'lib-1 缓存恢复',
      );

      // 切到 lib-2：旧缓存应被清空；新库请求挂起期间无缓存可显示。
      api.dashCompleter = Completer<HaosDashboardResponse>();
      api.statusCompleter = Completer<HaosStatus>();
      api.dash = HaosDashboardResponse(
        version: 3,
        dashboard: _dashboard(viewTitle: 'v-lib2', cardId: 'c-lib2'),
      );
      api.status = HaosStatus(
        configured: true,
        connected: true,
        state: 'connected',
      );
      container.read(libState.notifier).state = _lib('lib-2');
      await _waitUntil(() => _cacheRawOnDisk() == null, reason: '切换媒体库应清空旧缓存');
      await _waitUntil(() => api.dashCalls >= 2, reason: '新库应重新拉取');
      expect(container.read(haosControllerProvider).loaded, isFalse);

      // 新库刷新完成 → 写回新库缓存（归属 lib-2）。
      api.dashCompleter!.complete(
        HaosDashboardResponse(
          version: 3,
          dashboard: _dashboard(viewTitle: 'v-lib2', cardId: 'c-lib2'),
        ),
      );
      api.statusCompleter!.complete(api.status);
      await _waitUntil(() => _cacheVersionOnDisk() == 3, reason: '新库刷新后写回缓存');
      final cached = await HaosCacheStore.read();
      expect(cached!.libraryId, 'lib-2');
      expect(cached.dashboard.views.first.title, 'v-lib2');

      // 登出（活跃库置空）→ 清空缓存。
      container.read(libState.notifier).state = null;
      await _waitUntil(() => _cacheRawOnDisk() == null, reason: '登出应清空缓存');
      final st = container.read(haosControllerProvider);
      expect(st.loaded, isFalse);
      expect(st.dashboard.views, isEmpty);
    });
  });

  group('占位态渲染（首屏不显示实体 ID、不显示旧状态、不渲染控制）', () {
    HaEntity placeholder() => HaosEntityMeta(
      entityId: 'light.x',
      domain: 'light',
      name: '原始灯名',
    ).toPlaceholderEntity();

    HaosCard tile({
      String? title,
      bool showState = true,
      String entityId = 'light.x',
    }) {
      final c = HaosCard(id: 'c1', type: 'tile')
        ..entities = <String>[entityId]
        ..showState = showState;
      if (title != null) c.title = title;
      return c;
    }

    HaosState seedState({
      Map<String, HaEntity>? entities,
      bool entitiesLive = false,
      List<HaosCard>? cards,
    }) {
      final view = HaosView(
        id: 'v1',
        title: '我的家',
        sections: <HaosSection>[
          HaosSection(id: 's1', cards: cards ?? <HaosCard>[tile()]),
        ],
      );
      return HaosState(
        loaded: true,
        status: HaosStatus(
          configured: true,
          connected: true,
          state: 'connected',
        ),
        statusKnown: true,
        entities: entities ?? <String, HaEntity>{'light.x': placeholder()},
        entitiesLive: entitiesLive,
        dashboard: HaosDashboard(
          views: <HaosView>[view],
          entityOverrides: <String, HaosOverride>{
            'light.x': HaosOverride(name: '我的自定义灯'),
          },
        ),
      );
    }

    testWidgets('缓存占位实体：显示自定义名与「刷新中」，无点击入口', (tester) async {
      final s = await HaosStrings.load('zh');
      final seed = seedState();
      await tester.pumpWidget(
        _wrap(
          IconWallCell(card: tile(), strings: s, cellWidth: 100),
          seed: seed,
        ),
      );
      await tester.pump(const Duration(milliseconds: 30));
      expect(tester.takeException(), isNull);
      expect(find.text('我的自定义灯'), findsOneWidget);
      expect(find.text('light.x'), findsNothing, reason: '不得用实体 ID 冒充名称');
      expect(find.text(s.t('haos.state.pending')), findsOneWidget);
      expect(
        find.byType(MusicFlowPressable),
        findsNothing,
        reason: '状态未刷新时禁用点击控制，防止误判开关',
      );
    });

    testWidgets('无缓存元数据且快照未到：名称显示占位「…」，不显示实体 ID', (tester) async {
      final s = await HaosStrings.load('zh');
      final pendingSeed = seedState(
        entities: const <String, HaEntity>{},
        entitiesLive: false,
      );
      await tester.pumpWidget(
        _wrap(
          IconWallCell(
            card: tile(showState: false),
            strings: s,
            cellWidth: 100,
          ),
          seed: pendingSeed,
        ),
      );
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.text('…'), findsOneWidget);
      expect(find.text('light.x'), findsNothing);

      // 快照到达（live）但该实体确实不存在 → 才回退显示实体 ID。
      final liveSeed = seedState(
        entities: const <String, HaEntity>{},
        entitiesLive: true,
      );
      await tester.pumpWidget(
        _wrap(
          IconWallCell(
            card: tile(showState: false),
            strings: s,
            cellWidth: 100,
          ),
          seed: liveSeed,
        ),
      );
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.text('light.x'), findsOneWidget);
    });

    testWidgets('实体列表卡片：占位实体显示名称与「刷新中」且不渲染控制控件', (tester) async {
      final s = await HaosStrings.load('zh');
      final card = HaosCard(id: 'e1', type: 'entities')
        ..entities = <String>['light.x'];
      final seed = seedState(
        cards: <HaosCard>[card],
        entities: <String, HaEntity>{'light.x': placeholder()},
      );
      await tester.pumpWidget(
        _wrap(
          CardEntities(card: card, strings: s),
          seed: seed,
        ),
      );
      await tester.pump(const Duration(milliseconds: 30));
      expect(tester.takeException(), isNull);
      expect(find.text('我的自定义灯'), findsOneWidget);
      expect(find.text(s.t('haos.state.pending')), findsOneWidget);
      expect(find.byType(EntityControl), findsNothing);

      // 实时状态到达后：显示真实状态与控件。
      final live = placeholder().withState(state: 'on');
      final liveSeed = seedState(
        cards: <HaosCard>[card],
        entities: <String, HaEntity>{'light.x': live},
        entitiesLive: true,
      );
      await tester.pumpWidget(
        _wrap(
          CardEntities(card: card, strings: s),
          seed: liveSeed,
        ),
      );
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.byType(EntityControl), findsOneWidget);
      expect(find.text(s.t('haos.state.pending')), findsNothing);
    });
  });
}

String? _cacheRawOnDisk() {
  final f = File('${_tmpDir.path}${Platform.pathSeparator}$haosCacheKey.json');
  if (!f.existsSync()) return null;
  return f.readAsStringSync();
}

int? _cacheVersionOnDisk() {
  final raw = _cacheRawOnDisk();
  if (raw == null) return null;
  try {
    final doc = jsonDecode(raw);
    if (doc is Map && doc['version'] is num) {
      return (doc['version'] as num).toInt();
    }
  } catch (_) {}
  return null;
}
