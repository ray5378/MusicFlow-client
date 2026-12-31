// HAOS 自愈逻辑回归测试（controller 层，fake HaosApi）：
// 1) 打开时首次 GET 空仪表板且已连接 → 2s 后自动补拉并采纳非空结果；
// 2) 真正的空仪表板补拉仍为空 → 静默保持，不误伤；
// 3) 样例保存命中 409 → 自动 reload + 重放 + 重存成功。
import 'dart:async' show unawaited;

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/data/sources/subsonic_api_client.dart';
import 'package:musicflow_client/features/haos/api/haos_api.dart';
import 'package:musicflow_client/features/haos/logic/save_queue.dart' show SaveState;
import 'package:musicflow_client/features/haos/models/haos_models.dart';
import 'package:musicflow_client/features/haos/state/haos_controller.dart';

/// 打桩 HaosApi：按队列依次返回，超出队列时重复最后一项。
class _FakeHaosApi extends HaosApi {
  _FakeHaosApi() : super(SubsonicApiClient(dio: Dio()));

  List<HaosStatus> statusQueue = <HaosStatus>[];
  List<HaosDashboardResponse> dashQueue = <HaosDashboardResponse>[];
  // 每个元素为 putDashboard 的行为：返回版本号或抛异常。
  List<Object Function()> putBehaviors = <Object Function()>[];
  int dashCalls = 0;
  int putCalls = 0;

  @override
  Future<HaosStatus> fetchStatus() async {
    final i = statusQueue.isEmpty
        ? 0
        : (statusCalls < statusQueue.length ? statusCalls : statusQueue.length - 1);
    statusCalls++;
    return statusQueue.isEmpty ? HaosStatus() : statusQueue[i];
  }

  int statusCalls = 0;

  @override
  Future<HaosDashboardResponse> fetchDashboard() async {
    final i = dashQueue.isEmpty
        ? 0
        : (dashCalls < dashQueue.length ? dashCalls : dashQueue.length - 1);
    dashCalls++;
    return dashQueue[i];
  }

  @override
  Future<int> putDashboard(int baseVersion, HaosDashboard dashboard) async {
    final behavior = putCalls < putBehaviors.length
        ? putBehaviors[putCalls]
        : () => baseVersion + 1;
    putCalls++;
    final result = behavior();
    if (result is Exception) throw result;
    return result as int;
  }
}

HaosDashboard _oneCardDashboard() {
  final view = HaosView(
    id: 'view-1',
    title: '我的家',
    sections: <HaosSection>[
      HaosSection(
        id: 'sec-1',
        cards: <HaosCard>[
          HaosCard(id: 'card-1', type: 'tile')..entities = <String>['light.x'],
        ],
      ),
    ],
  );
  return HaosDashboard(views: <HaosView>[view]);
}

int _countCards(HaosDashboard d) =>
    d.views.fold<int>(0, (n, v) => n + v.sections.fold<int>(0, (m, s) => m + s.cards.length));

HaosController _notifier(ProviderContainer container) {
  // autoDispose provider 无 listener 会被即时销毁（真实页面有 watch），
  // 测试里挂一个空 listen 保活。
  container.listen(haosControllerProvider, (_, __) {});
  return container.read(haosControllerProvider.notifier);
}

void main() {
  test('load: 首次 GET 空仪表板且已连接 → 2s 自动补拉并采纳非空结果', () {
    fakeAsync((async) {
      final api = _FakeHaosApi();
      api.statusQueue = <HaosStatus>[
        HaosStatus(configured: true, connected: true, state: 'connected'),
      ];
      api.dashQueue = <HaosDashboardResponse>[
        HaosDashboardResponse(version: 1, dashboard: HaosDashboard()),
        HaosDashboardResponse(version: 2, dashboard: _oneCardDashboard()),
      ];
      final container = ProviderContainer(
        overrides: <Override>[haosApiProvider.overrideWithValue(api)],
      );
      unawaited(_notifier(container).load());
      async.flushMicrotasks();
      var st = container.read(haosControllerProvider);
      expect(st.loaded, isTrue, reason: '首次 load 应成功');
      expect(_countCards(st.dashboard), 0, reason: '首次 GET 返回空仪表板');
      async.elapse(const Duration(milliseconds: 2100));
      st = container.read(haosControllerProvider);
      expect(api.dashCalls, 2, reason: '应触发一次空仪表板补拉');
      expect(st.version, 2);
      expect(_countCards(st.dashboard), 1, reason: '补拉命中非空结果应整体替换');
      container.dispose();
    });
  });

  test('load: 真正的空仪表板补拉仍为空 → 保持空且不报错', () {
    fakeAsync((async) {
      final api = _FakeHaosApi();
      api.statusQueue = <HaosStatus>[
        HaosStatus(configured: true, connected: true, state: 'connected'),
      ];
      api.dashQueue = <HaosDashboardResponse>[
        HaosDashboardResponse(version: 1, dashboard: HaosDashboard()),
        HaosDashboardResponse(version: 1, dashboard: HaosDashboard()),
      ];
      final container = ProviderContainer(
        overrides: <Override>[haosApiProvider.overrideWithValue(api)],
      );
      unawaited(_notifier(container).load());
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 2100));
      final st = container.read(haosControllerProvider);
      expect(api.dashCalls, 2);
      expect(_countCards(st.dashboard), 0, reason: '服务端确实为空时不得凭空造卡片');
      expect(st.loadError, isEmpty);
      container.dispose();
    });
  });

  test('load: 连接未建立（connected=false）→ 不补拉', () {
    fakeAsync((async) {
      final api = _FakeHaosApi();
      api.statusQueue = <HaosStatus>[HaosStatus(configured: true, connected: false)];
      api.dashQueue = <HaosDashboardResponse>[
        HaosDashboardResponse(version: 1, dashboard: HaosDashboard()),
      ];
      final container = ProviderContainer(
        overrides: <Override>[haosApiProvider.overrideWithValue(api)],
      );
      unawaited(_notifier(container).load());
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 2100));
      expect(api.dashCalls, 1, reason: '未连接时不补拉');
      container.dispose();
    });
  });

  test('applySampleLayout: 保存 409 → 自动 reload + 重放 + 重存成功', () async {
    final api = _FakeHaosApi();
    api.statusQueue = <HaosStatus>[
      HaosStatus(configured: true, connected: true, state: 'connected'),
    ];
    api.dashQueue = <HaosDashboardResponse>[
      HaosDashboardResponse(version: 5, dashboard: _oneCardDashboard()),
      HaosDashboardResponse(version: 9, dashboard: _oneCardDashboard()),
    ];
    api.putBehaviors = <Object Function()>[
      () => throw HaosApiException(
            statusCode: 409,
            code: 'VERSION_CONFLICT',
            message: 'dashboard version conflict',
            currentVersion: 9,
          ),
      () => 10,
    ];
    final container = ProviderContainer(
      overrides: <Override>[haosApiProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    await _notifier(container).load();
    expect(container.read(haosControllerProvider).version, 5);

    await _notifier(container).applySampleLayout((HaosDashboard draft) {
      draft.views.first.sections.first.cards.add(
        HaosCard(id: 'card-2', type: 'tile')..entities = <String>['switch.y'],
      );
    });

    final st = container.read(haosControllerProvider);
    expect(api.putCalls, 2, reason: '冲突后应自动重存一次');
    expect(st.conflict, isFalse, reason: '自愈成功后冲突横幅应清除');
    expect(st.version, 10);
    expect(_countCards(st.dashboard), 2, reason: '样例卡片最终应落盘');
    expect(st.saveState, SaveState.saved);
  });

  test('applySampleLayout: 二次冲突 → 保留冲突横幅交由用户处理', () async {
    final api = _FakeHaosApi();
    api.statusQueue = <HaosStatus>[
      HaosStatus(configured: true, connected: true, state: 'connected'),
    ];
    api.dashQueue = <HaosDashboardResponse>[
      HaosDashboardResponse(version: 5, dashboard: _oneCardDashboard()),
      HaosDashboardResponse(version: 9, dashboard: _oneCardDashboard()),
    ];
    api.putBehaviors = <Object Function()>[
      () => throw HaosApiException(
            statusCode: 409,
            code: 'VERSION_CONFLICT',
            message: 'conflict',
            currentVersion: 9,
          ),
      () => throw HaosApiException(
            statusCode: 409,
            code: 'VERSION_CONFLICT',
            message: 'conflict again',
            currentVersion: 12,
          ),
    ];
    final container = ProviderContainer(
      overrides: <Override>[haosApiProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    await _notifier(container).load();
    await _notifier(container).applySampleLayout((HaosDashboard draft) {
      draft.views.first.sections.first.cards.add(
        HaosCard(id: 'card-2', type: 'tile')..entities = <String>['switch.y'],
      );
    });
    final st = container.read(haosControllerProvider);
    expect(api.putCalls, 2);
    expect(st.conflict, isTrue, reason: '二次冲突应保留横幅');
    expect(st.conflictVersion, 12);
  });
}
