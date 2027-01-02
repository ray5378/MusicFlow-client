// HAOS 页面状态（Riverpod）：状态/实体快照（WS 实时）、仪表板（自动保存 + 版本冲突）、
// 实体控制动作；镜像 Web 端 store.ts 行为（断线退避重连 1s/2s/5s/10s/30s，重连后快照整体替换）。
import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/core/utils/server_url_security.dart';
import 'package:musicflow_client/data/models/music_library.dart';
import 'package:musicflow_client/providers/api/api_provider.dart';
import 'package:musicflow_client/providers/library/library_provider.dart';

import '../api/haos_api.dart';
import '../logic/haos_cache.dart';
import '../logic/icon_map.dart';
import '../logic/icon_wall.dart';
import '../logic/save_queue.dart';
import '../models/haos_models.dart';

const String _logTag = 'HAOS';
const List<int> _wsBackoffMs = <int>[1000, 2000, 5000, 10000, 30000];

final haosApiProvider = Provider<HaosApi>((ref) {
  return HaosApi(ref.watch(subsonicApiClientProvider));
});

class HaosCameraStream {
  const HaosCameraStream({required this.url, required this.headers});

  final String url;
  final Map<String, String> headers;
}

class HaosState {
  const HaosState({
    this.loading = false,
    this.loaded = false,
    this.disabled = false,
    this.loadError = '',
    required this.status,
    this.statusKnown = false,
    this.entities = const <String, HaEntity>{},
    this.entitiesLive = false,
    this.areas = const <HaArea>[],
    required this.dashboard,
    this.version = 0,
    this.activeViewId = '',
    this.editing = false,
    this.saveState = SaveState.idle,
    this.saveError = '',
    this.conflict = false,
    this.conflictVersion,
    this.wsConnected = false,
    this.reconnecting = false,
  });

  final bool loading;
  final bool loaded;

  /// 服务端全局开关关闭（403 HAOS_DISABLED）：页面显示管理员停用提示。
  final bool disabled;
  final String loadError;
  final HaosStatus status;

  /// 连接状态是否已从网络/WS 拿到（缓存恢复首屏时为 false，避免误闪「未配置」）。
  final bool statusKnown;
  final Map<String, HaEntity> entities;

  /// 实体快照是否已由服务端 WS 推送（false 时 entities 若存在只是缓存占位，
  /// 状态为空串；UI 据此把缺失实体显示为占位而非实体 ID）。
  final bool entitiesLive;
  final List<HaArea> areas;
  final HaosDashboard dashboard;
  final int version;
  final String activeViewId;
  final bool editing;
  final SaveState saveState;
  final String saveError;
  final bool conflict;
  final int? conflictVersion;
  final bool wsConnected;
  final bool reconnecting;

  List<HaEntity> get entityList => entities.values.toList();

  HaosView? get activeView {
    for (final v in dashboard.views) {
      if (v.id == activeViewId) return v;
    }
    return dashboard.views.isEmpty ? null : dashboard.views.first;
  }

  HaosState copyWith({
    bool? loading,
    bool? loaded,
    bool? disabled,
    String? loadError,
    HaosStatus? status,
    bool? statusKnown,
    Map<String, HaEntity>? entities,
    bool? entitiesLive,
    List<HaArea>? areas,
    HaosDashboard? dashboard,
    int? version,
    String? activeViewId,
    bool? editing,
    SaveState? saveState,
    String? saveError,
    bool? conflict,
    int? conflictVersion,
    bool clearConflictVersion = false,
    bool? wsConnected,
    bool? reconnecting,
  }) {
    return HaosState(
      loading: loading ?? this.loading,
      loaded: loaded ?? this.loaded,
      disabled: disabled ?? this.disabled,
      loadError: loadError ?? this.loadError,
      status: status ?? this.status,
      statusKnown: statusKnown ?? this.statusKnown,
      entities: entities ?? this.entities,
      entitiesLive: entitiesLive ?? this.entitiesLive,
      areas: areas ?? this.areas,
      dashboard: dashboard ?? this.dashboard,
      version: version ?? this.version,
      activeViewId: activeViewId ?? this.activeViewId,
      editing: editing ?? this.editing,
      saveState: saveState ?? this.saveState,
      saveError: saveError ?? this.saveError,
      conflict: conflict ?? this.conflict,
      conflictVersion: clearConflictVersion
          ? null
          : (conflictVersion ?? this.conflictVersion),
      wsConnected: wsConnected ?? this.wsConnected,
      reconnecting: reconnecting ?? this.reconnecting,
    );
  }
}

class HaosController extends Notifier<HaosState> {
  late SaveQueue _saveQueue;
  bool _disposed = false;

  /// 在途加载所属代际（null 表示无在途加载）。按代际去重而不是简单布尔：
  /// 旧库请求未返回时切换媒体库，新代际必须能立即发起新的加载，且旧请求
  /// 返回后不得清掉新请求的在途标记。
  int? _loadInFlightEpoch;
  Timer? _emptyRefetchTimer;
  bool _emptyRefetchScheduled = false;

  /// 缓存代际：切换媒体库/登出/清缓存时自增，用来淘汰在途的缓存读写与旧库加载。
  int _cacheEpoch = 0;

  /// 最新状态快照。dispose 回调里禁止读 `state` getter：元素已被
  /// invalidate 标记为过期，riverpod 的 Notifier.state getter 会先 flush，
  /// 同步重跑 build()——正好发生在 riverpod runOnDispose 遍历回调列表
  /// 期间，重跑的 build() 往同一列表 add 回调，抛
  /// "Concurrent modification during iteration"。故用 listenSelf 维护
  /// 快照供 dispose 日志读取。
  HaosState? _lastState;

  WebSocketChannel? _ws;
  StreamSubscription<dynamic>? _wsSub;
  bool _wsClosedByUser = false;
  Timer? _wsReconnectTimer;
  int _wsAttempt = 0;
  String? _jwt;

  @override
  HaosState build() {
    _saveQueue = SaveQueue(
      delayMs: 300,
      getVersion: () => state.version,
      getDashboard: () => state.dashboard,
      save: (payload) async {
        try {
          final v = await ref
              .read(haosApiProvider)
              .putDashboard(payload.version, payload.dashboard);
          return SaveOutcome.ok(v);
        } on HaosApiException catch (e) {
          if (e.isConflict) {
            Logger.warnWithTag(
              _logTag,
              'dashboard save conflict baseVersion=${payload.version} '
              'serverVersion=${e.currentVersion}',
            );
            return SaveOutcome.conflict(e.currentVersion);
          }
          return SaveOutcome.error(e.message);
        } catch (e) {
          return SaveOutcome.error('$e');
        }
      },
      onState: (event) {
        if (_disposed) return;
        switch (event.state) {
          case SaveState.saving:
            state = state.copyWith(saveState: SaveState.saving);
          case SaveState.saved:
            state = state.copyWith(saveState: SaveState.saved, saveError: '');
            // 保存成功（state.version 已由 onVersion 更新）→ 立即写回本地缓存。
            unawaited(_writeCache());
          case SaveState.error:
            if (event.conflict) {
              state = state.copyWith(
                saveState: SaveState.error,
                conflict: true,
                conflictVersion: event.currentVersion,
                saveError: '',
              );
            } else {
              state = state.copyWith(
                saveState: SaveState.error,
                saveError: event.error,
              );
            }
          case SaveState.idle:
            state = state.copyWith(saveState: SaveState.idle);
        }
      },
      onVersion: (v) {
        if (_disposed) return;
        state = state.copyWith(version: v);
      },
    );
    listenSelf((_, next) => _lastState = next);
    ref.onDispose(() {
      final snapshot = _lastState;
      Logger.infoWithTag(
        _logTag,
        'controller disposed '
        'loaded=${snapshot?.loaded} version=${snapshot?.version} '
        'cards=${snapshot == null ? 0 : _countCards(snapshot.dashboard)}',
      );
      _disposed = true;
      _teardown();
    });
    Logger.infoWithTag(_logTag, 'controller created');
    // 后台常驻连接：由活跃库变化驱动（登录/启动恢复会话 → 连接；
    // 切换媒体库 → 断开旧连接并重连新库；登出/无活跃库 → 断开并清空）。
    ref.listen<MusicLibrary?>(activeLibraryProvider, (prev, next) {
      final prevId = prev?.id ?? '';
      final nextId = next?.id ?? '';
      if (prevId == nextId) return;
      Logger.infoWithTag(_logTag, 'active library changed $prevId -> $nextId');
      disconnectSocket();
      _jwt = null;
      _cacheEpoch++;
      state = HaosState(status: HaosStatus(), dashboard: HaosDashboard());
      unawaited(_handleLibrarySwitch(nextId));
    });
    // keep-alive 控制器可能在页面外（登录监听器）首次实例化，此时活跃库
    // 已就绪：立即后台连接，保证登录后无需进入 HAOS 页即有实时卡片状态。
    // 活跃库链路（数据库）在极端环境不可用时降级为不后台连接，页面进入时
    // 仍可正常 load/connect。
    MusicLibrary? initialLibrary;
    try {
      initialLibrary = ref.read(activeLibraryProvider);
    } catch (e) {
      Logger.warnWithTag(_logTag, 'read active library failed: $e');
    }
    if ((initialLibrary?.id ?? '').isNotEmpty) {
      Future<void>.microtask(() => unawaited(_bootstrap()));
    }
    return HaosState(status: HaosStatus(), dashboard: HaosDashboard());
  }

  HaosApi get _api => ref.read(haosApiProvider);

  // ---------- 加载 ----------
  Future<void> load() async {
    if (_disposed || _loadInFlightEpoch == _cacheEpoch) return;
    _loadInFlightEpoch = _cacheEpoch;
    try {
      await _loadInner();
    } finally {
      if (_loadInFlightEpoch == _cacheEpoch) _loadInFlightEpoch = null;
    }
  }

  Future<void> _loadInner() async {
    if (_disposed) return;
    final epoch = _cacheEpoch;
    state = state.copyWith(loading: true, loadError: '', disabled: false);
    try {
      final results = await Future.wait<dynamic>(<Future<dynamic>>[
        _api.fetchStatus(),
        _api.fetchDashboard(),
      ]);
      if (_disposed || epoch != _cacheEpoch) {
        Logger.infoWithTag(
          _logTag,
          'load aborted (disposed or library changed)',
        );
        return;
      }
      final st = results[0] as HaosStatus;
      final db = results[1] as HaosDashboardResponse;
      // 编辑中/自动保存在途：不得用服务端数据覆盖本地草稿（只刷新连接状态）。
      if (state.editing || _saveQueue.hasPending) {
        state = state.copyWith(
          loading: false,
          status: st,
          statusKnown: true,
          disabled: false,
          loadError: '',
        );
        Logger.infoWithTag(
          _logTag,
          'dashboard load skipped (editing or save pending)',
        );
        return;
      }
      _saveQueue.reset();
      state = state.copyWith(
        loading: false,
        loaded: true,
        disabled: false,
        loadError: '',
        status: st,
        statusKnown: true,
        version: db.version,
        dashboard: db.dashboard,
        conflict: false,
        clearConflictVersion: true,
        saveState: SaveState.idle,
        saveError: '',
      );
      _ensureViews();
      unawaited(_writeCache());
      final cards = _countCards(state.dashboard);
      Logger.infoWithTag(
        _logTag,
        'dashboard loaded version=${db.version} views=${db.dashboard.views.length} '
        'cards=$cards connected=${st.connected}',
      );
      if (cards == 0 && st.connected) {
        _scheduleEmptyRefetch();
      }
    } on HaosApiException catch (e) {
      if (_disposed || epoch != _cacheEpoch) return;
      Logger.warnWithTag(
        _logTag,
        'dashboard load failed status=${e.statusCode} code=${e.code}',
        e,
      );
      if (e.isDisabled) {
        unawaited(_clearCache());
        state = state.copyWith(
          loading: false,
          loaded: false,
          disabled: true,
          loadError: '',
        );
        return;
      }
      state = state.copyWith(loading: false, loadError: e.message);
    } catch (e) {
      if (_disposed || epoch != _cacheEpoch) return;
      state = state.copyWith(loading: false, loadError: '$e');
    }
  }

  /// 登录后后台常驻连接（不依赖 HAOS 页面是否打开）：先拉最新仪表板/状态，
  /// 随后建立 WS 保持实体状态实时。已有本地缓存首屏时同样执行（后台静默
  /// 刷新并替换，不阻塞已显示的缓存内容）。
  ///
  /// 摄像头不受影响：拉流由 haosCameraVisible 三重门控控制，仅当摄像头卡片
  /// 实际显示到画面时才开始加载；后台连接只同步实体状态数据。
  Future<void> _backgroundConnect() async {
    if (_disposed) return;
    if (!state.loading && !state.disabled) {
      await load();
      if (_disposed) return;
    }
    if (_disposed || state.disabled) return;
    await connectSocket();
  }

  // ---------- 本地缓存（配置 + 实体静态元数据，不含实体实时状态） ----------

  /// 启动入口：先恢复本地缓存渲染首屏，再后台刷新（网络失败时保留缓存可看）。
  Future<void> _bootstrap() async {
    if (_disposed) return;
    await _restoreCache();
    if (_disposed) return;
    await _backgroundConnect();
  }

  /// 切换媒体库/登出：清空当前缓存后再按新库重新初始化。
  Future<void> _handleLibrarySwitch(String nextLibraryId) async {
    await _clearCache();
    if (_disposed || nextLibraryId.isEmpty) return;
    await _bootstrap();
  }

  Future<void> _clearCache() async {
    _cacheEpoch++;
    if (_disposed) return;
    try {
      await HaosCacheStore.clear();
    } catch (e) {
      Logger.warnWithTag(_logTag, 'cache clear failed', e);
    }
  }

  String _libraryId() {
    try {
      return ref.read(activeLibraryProvider)?.id ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 用本地缓存先渲染首屏（不联网）。仅当缓存属于当前「服务端 + 媒体库」时采用。
  Future<void> _restoreCache() async {
    if (_disposed || state.loaded) return;
    final libId = _libraryId();
    if (libId.isEmpty) return;
    final epoch = _cacheEpoch;
    try {
      final server = await _serverBase();
      if (server.isEmpty) return;
      final data = await HaosCacheStore.read();
      if (data == null) return;
      if (data.server != server || data.libraryId != libId) return;
      if (_disposed || epoch != _cacheEpoch || state.loaded) return;
      final placeholder = <String, HaEntity>{
        for (final m in data.entities) m.entityId: m.toPlaceholderEntity(),
      };
      state = state.copyWith(
        loading: false,
        loaded: true,
        disabled: false,
        loadError: '',
        dashboard: data.dashboard,
        version: data.version,
        entities: placeholder,
        areas: data.areas,
        conflict: false,
        clearConflictVersion: true,
        saveState: SaveState.idle,
        saveError: '',
      );
      _ensureViews();
      Logger.infoWithTag(
        _logTag,
        'cache restored version=${data.version} '
        'views=${data.dashboard.views.length} entities=${data.entities.length}',
      );
    } catch (e) {
      Logger.warnWithTag(_logTag, 'cache restore failed', e);
    }
  }

  /// 把当前仪表板配置 + 实体静态元数据写入本地缓存（不写实体实时状态）。
  Future<void> _writeCache() async {
    if (_disposed) return;
    final snap = state;
    if (!snap.loaded || snap.disabled) return;
    final libId = _libraryId();
    if (libId.isEmpty) return;
    final epoch = _cacheEpoch;
    try {
      final server = await _serverBase();
      if (server.isEmpty || _disposed || epoch != _cacheEpoch) return;
      final data = HaosCacheData(
        server: server,
        libraryId: libId,
        version: snap.version,
        dashboard: snap.dashboard,
        areas: snap.areas,
        entities: <HaosEntityMeta>[
          for (final e in snap.entities.values) HaosEntityMeta.fromEntity(e),
        ],
        savedAt: DateTime.now().millisecondsSinceEpoch,
      );
      if (_disposed || epoch != _cacheEpoch) return;
      await HaosCacheStore.write(data);
    } catch (e) {
      Logger.warnWithTag(_logTag, 'cache write failed', e);
    }
  }

  Future<void> refreshStatus() async {
    try {
      final st = await _api.fetchStatus();
      if (_disposed) return;
      state = state.copyWith(status: st, statusKnown: true, disabled: false);
    } on HaosApiException catch (e) {
      if (_disposed) return;
      if (e.isDisabled) {
        unawaited(_clearCache());
        state = state.copyWith(disabled: true, loaded: false);
      }
    } catch (_) {
      // 状态刷新失败不打断页面，WS 会继续推送
    }
  }

  // ---------- 空仪表板自愈补拉 ----------

  static int _countCards(HaosDashboard d) => d.views.fold<int>(
    0,
    (n, v) => n + v.sections.fold<int>(0, (m, s) => m + s.cards.length),
  );

  /// 打开时首次 GET 返回空仪表板但 HA 已连接：延迟补拉一次。
  ///
  /// 背景：实测出现过「打开为空、稍后重新加载就能拿到完整布局」的竞态
  /// （首响应与多端保存并发窗口相关）。空 + 已连接时自动补拉一次，命中
  /// 非空结果则整体替换，命中仍为空则静默放弃（真正的空仪表板不受影响）。
  void _scheduleEmptyRefetch() {
    if (_disposed || _emptyRefetchScheduled) return;
    _emptyRefetchScheduled = true;
    _emptyRefetchTimer?.cancel();
    _emptyRefetchTimer = Timer(const Duration(milliseconds: 2000), () {
      _emptyRefetchTimer = null;
      unawaited(_refetchIfEmpty());
    });
  }

  Future<void> _refetchIfEmpty() async {
    if (_disposed || !state.loaded) return;
    // 用户已开始编辑或自动保存在途：不得覆盖本地状态。
    if (state.editing || _saveQueue.hasPending) return;
    if (_countCards(state.dashboard) > 0) return;
    try {
      final db = await _api.fetchDashboard();
      if (_disposed || !state.loaded) return;
      if (state.editing || _saveQueue.hasPending) return;
      if (_countCards(state.dashboard) > 0) return;
      if (_countCards(db.dashboard) == 0) return;
      Logger.infoWithTag(
        _logTag,
        'empty dashboard refetched version=${db.version} '
        'cards=${_countCards(db.dashboard)}',
      );
      _saveQueue.reset();
      state = state.copyWith(
        version: db.version,
        dashboard: db.dashboard,
        conflict: false,
        clearConflictVersion: true,
        saveState: SaveState.idle,
        saveError: '',
      );
      _ensureViews();
      unawaited(_writeCache());
    } catch (e) {
      Logger.warnWithTag(_logTag, 'empty dashboard refetch failed', e);
    }
  }

  /// 样例布局写入（带 409 冲突自愈）：应用样例 → 防抖保存；命中冲突时自动
  /// 重拉服务端最新仪表板并重放样例再存一次；二次冲突保留冲突横幅（交由
  /// 用户手动「重新加载」），不再把常见竞态暴露给用户。
  Future<void> applySampleLayout(
    void Function(HaosDashboard draft) mutate,
  ) async {
    updateDashboard(mutate);
    await _saveQueue.flush();
    if (_disposed || !state.conflict) return;
    Logger.infoWithTag(
      _logTag,
      'sample save conflict, auto reload & retry '
      'serverVersion=${state.conflictVersion}',
    );
    final err = await reloadDashboard();
    if (err != null || _disposed || state.conflict) return;
    updateDashboard(mutate);
    await _saveQueue.flush();
  }

  Future<String?> reloadDashboard() async {
    try {
      final db = await _api.fetchDashboard();
      if (_disposed) return null;
      _saveQueue.reset();
      state = state.copyWith(
        version: db.version,
        dashboard: db.dashboard,
        conflict: false,
        clearConflictVersion: true,
        saveState: SaveState.idle,
        saveError: '',
      );
      _ensureViews();
      unawaited(_writeCache());
      return null;
    } on HaosApiException catch (e) {
      return e.message;
    } catch (e) {
      return '$e';
    }
  }

  void _ensureViews() {
    final d = state.dashboard;
    if (d.views.isEmpty) {
      final next = d.copy();
      next.views.add(
        HaosView(
          id: nextViewId(<HaosView>[]),
          title: '',
          sections: <HaosSection>[createSection()],
        ),
      );
      state = state.copyWith(dashboard: next);
    } else {
      var changed = false;
      final next = d.copy();
      for (final v in next.views) {
        if (v.sections.isEmpty) {
          v.sections.add(createSection());
          changed = true;
        }
      }
      if (changed) state = state.copyWith(dashboard: next);
    }
    final views = state.dashboard.views;
    final hasActive = views.any((v) => v.id == state.activeViewId);
    if (!hasActive) {
      state = state.copyWith(activeViewId: views.isEmpty ? '' : views.first.id);
    }
  }

  void applyStatusRaw(dynamic raw) {
    if (_disposed) return;
    state = state.copyWith(status: state.status.merge(raw), statusKnown: true);
    if (raw is Map && raw['configured'] == false) clearRuntimeState();
  }

  void applyStatus(HaosStatus st) {
    if (_disposed) return;
    state = state.copyWith(status: st, disabled: false);
  }

  void clearRuntimeState() {
    if (_disposed) return;
    state = state.copyWith(
      entities: const <String, HaEntity>{},
      entitiesLive: false,
      areas: const <HaArea>[],
    );
  }

  // ---------- 重连 / WebSocket ----------
  Future<String?> reconnect() async {
    if (_disposed) return null;
    state = state.copyWith(reconnecting: true);
    try {
      await _api.postReconnect();
      await refreshStatus();
      await connectSocket();
      return null;
    } on HaosApiException catch (e) {
      return e.message;
    } catch (e) {
      return '$e';
    } finally {
      if (!_disposed) state = state.copyWith(reconnecting: false);
    }
  }

  Future<String> _serverBase() async {
    final addr = ref.read(activeAddressProvider)?.url ?? '';
    final normalized = normalizeServerBaseUrl(addr);
    if (normalized.isNotEmpty) return normalized;
    try {
      return normalizeServerBaseUrl(
        ref.read(subsonicApiClientProvider).dio.options.baseUrl,
      );
    } catch (_) {
      return '';
    }
  }

  Future<String?> _resolveToken({bool force = false}) async {
    if (!force && (_jwt ?? '').isNotEmpty) return _jwt;
    final lib = ref.read(activeLibraryProvider);
    if (lib == null) return null;
    if ((lib.username ?? '').isNotEmpty && (lib.password ?? '').isNotEmpty) {
      try {
        final dio = ref.read(dioProvider);
        final base = await _serverBase();
        if (base.isEmpty) return null;
        final resp = await dio.post<Map<String, dynamic>>(
          joinServerUrl(base, '/rest/api/v1/auth/login'),
          data: <String, String>{
            'username': lib.username!,
            'password': lib.password!,
          },
          options: Options(contentType: 'application/json'),
        );
        final token = resp.data?['token'];
        if (token is String && token.isNotEmpty) {
          _jwt = token;
          return token;
        }
      } catch (e) {
        Logger.warnWithTag(_logTag, 'login for ws/haos token failed', e);
      }
    }
    return null;
  }

  Future<HaosCameraStream?> buildCameraStream(String entityId) async {
    final token = await _resolveToken();
    if (token == null || token.isEmpty) return null;
    final base = await _serverBase();
    if (base.isEmpty) return null;
    final url = joinServerUrl(base, HaosApi.cameraStreamPath(entityId));
    return HaosCameraStream(
      url: url,
      headers: <String, String>{'Authorization': 'Bearer $token'},
    );
  }

  Future<HaosCameraStream?> refreshCameraStream(String entityId) async {
    _jwt = null;
    return buildCameraStream(entityId);
  }

  /// 摄像头单帧快照入口（对齐 HA 前端 hui-image.ts 10s 定时快照）：
  /// 与 HLS 共用同源代理与 Bearer 鉴权，[bust] 绕开 Flutter 图片缓存。
  Future<HaosCameraStream?> buildCameraSnapshot(
    String entityId, {
    int bust = 0,
    bool refreshToken = false,
  }) async {
    if (refreshToken) _jwt = null;
    final token = await _resolveToken();
    if (token == null || token.isEmpty) return null;
    final base = await _serverBase();
    if (base.isEmpty) return null;
    final url = joinServerUrl(base, HaosApi.cameraSnapshotPath(entityId, bust: bust));
    return HaosCameraStream(
      url: url,
      headers: <String, String>{'Authorization': 'Bearer $token'},
    );
  }

  Future<void> connectSocket() async {
    if (_disposed) return;
    _clearWsTimer();
    if (_ws != null) return;
    _wsClosedByUser = false;
    final token = await _resolveToken();
    if (_disposed || _wsClosedByUser) return;
    if (token == null || token.isEmpty) {
      Logger.warnWithTag(_logTag, 'no token for /ws/haos, retry later');
      _scheduleWsReconnect();
      return;
    }
    final base = await _serverBase();
    if (_disposed || _wsClosedByUser) return;
    if (base.isEmpty) {
      _scheduleWsReconnect();
      return;
    }
    final wsBase = base.startsWith('https://')
        ? 'wss://${base.substring(8)}'
        : base.startsWith('http://')
        ? 'ws://${base.substring(7)}'
        : base;
    final uri = Uri.parse(
      '$wsBase/ws/haos',
    ).replace(queryParameters: <String, String>{'token': token});
    try {
      final channel = WebSocketChannel.connect(uri);
      _ws = channel;
      // ready 必须显式捕获：连接被拒时错误发生在 ready 上而非 stream 上。
      unawaited(
        channel.ready
            .then((_) {
              if (_disposed || _ws != channel) return;
              _wsAttempt = 0;
              state = state.copyWith(wsConnected: true);
              // 后台常驻自愈：连接建立时若仪表板尚未加载（如启动早期服务端
              // 暂不可达，load 失败后由 WS 兜底），补拉一次确保布局/状态就绪。
              if (!state.loaded && !state.loading && !state.disabled) {
                unawaited(load());
              }
            })
            .catchError((Object e) {
              Logger.warnWithTag(_logTag, 'ws/haos connect failed', e);
              _handleWsClosed(channel);
            }),
      );
      _wsSub = channel.stream.listen(
        _onWsMessage,
        onError: (Object e) {
          Logger.warnWithTag(_logTag, 'ws/haos error', e);
          _handleWsClosed(channel);
        },
        onDone: () {
          _handleWsClosed(channel);
        },
      );
    } catch (e) {
      Logger.warnWithTag(_logTag, 'ws/haos create failed', e);
      _scheduleWsReconnect();
    }
  }

  void _handleWsClosed(WebSocketChannel channel) {
    if (_ws == channel) {
      _ws = null;
      _wsSub?.cancel();
      _wsSub = null;
      if (!_disposed) state = state.copyWith(wsConnected: false);
    }
    if (!_wsClosedByUser) _scheduleWsReconnect();
  }

  void _onWsMessage(dynamic raw) {
    if (_disposed) return;
    if (raw is! String) return;
    dynamic msg;
    try {
      msg = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (msg is! Map) return;
    final type = msg['type'];
    if (type == 'haos_status') {
      applyStatusRaw(msg);
    } else if (type == 'haos_snapshot') {
      final map = <String, HaEntity>{};
      final list = msg['entities'];
      if (list is List) {
        for (final e in list) {
          final entity = HaEntity.fromJson(e);
          if (entity != null) map[entity.entityId] = entity;
        }
      }
      final areaList = <HaArea>[];
      final rawAreas = msg['areas'];
      if (rawAreas is List) {
        for (final a in rawAreas) {
          final area = HaArea.fromJson(a);
          if (area != null) areaList.add(area);
        }
      }
      var st = state.status;
      if (msg['haVersion'] is String &&
          (msg['haVersion'] as String).isNotEmpty) {
        st = st.copyWith(haVersion: msg['haVersion'] as String);
      }
      if (msg['lastSyncAt'] is String) {
        st = st.copyWith(lastSyncAt: msg['lastSyncAt'] as String);
      }
      state = state.copyWith(
        entities: map,
        areas: areaList,
        status: st,
        entitiesLive: true,
      );
      // 快照带来最新实体静态元数据与区域名 → 写回缓存（仍不含实时状态）。
      unawaited(_writeCache());
    } else if (type == 'haos_state_changed') {
      final id = msg['entity_id'];
      if (id is! String) return;
      final prev = state.entities[id];
      if (prev == null) return;
      final next = Map<String, HaEntity>.of(state.entities);
      next[id] = prev.withState(
        state: msg['state'] is String ? msg['state'] as String : prev.state,
        attributes: msg['attributes'] is Map
            ? Map<String, dynamic>.from(msg['attributes'] as Map)
            : prev.attributes,
        lastChanged: msg['last_changed'] is String
            ? msg['last_changed'] as String
            : null,
        lastUpdated: msg['last_updated'] is String
            ? msg['last_updated'] as String
            : null,
      );
      state = state.copyWith(entities: next);
    } else if (type == 'ping') {
      // 服务端心跳：无需回包（与 Web 端一致，仅保持连接）
    }
  }

  void _clearWsTimer() {
    _wsReconnectTimer?.cancel();
    _wsReconnectTimer = null;
  }

  void _scheduleWsReconnect() {
    if (_disposed || _wsClosedByUser) return;
    final delay = _wsBackoffMs[_wsAttempt.clamp(0, _wsBackoffMs.length - 1)];
    _wsAttempt += 1;
    _clearWsTimer();
    _wsReconnectTimer = Timer(Duration(milliseconds: delay), () {
      _wsReconnectTimer = null;
      unawaited(connectSocket());
    });
  }

  void disconnectSocket() {
    _wsClosedByUser = true;
    _clearWsTimer();
    _wsSub?.cancel();
    _wsSub = null;
    final ws = _ws;
    _ws = null;
    if (ws != null) {
      try {
        ws.sink.close();
      } catch (_) {}
    }
    if (!_disposed) state = state.copyWith(wsConnected: false);
  }

  /// 供 WS 事件监听（连接成功时更新 wsConnected；在 onData 首个事件时置位）。
  void markWsConnected() {
    if (_disposed) return;
    if (!state.wsConnected) state = state.copyWith(wsConnected: true);
  }

  // ---------- 仪表板编辑与自动保存 ----------
  void updateDashboard(void Function(HaosDashboard draft) mutator) {
    if (_disposed) return;
    final next = state.dashboard.copy();
    mutator(next);
    state = state.copyWith(dashboard: next);
    _ensureViews();
    if (!state.conflict) _saveQueue.schedule();
  }

  Future<void> flushSave() => _saveQueue.flush();

  Future<void> retrySave() => _saveQueue.retry();

  void setEditing(bool value) {
    if (_disposed) return;
    state = state.copyWith(editing: value);
  }

  void setActiveView(String id) {
    if (_disposed) return;
    state = state.copyWith(activeViewId: id);
  }

  HaEntity? getEntity(String entityId) => state.entities[entityId];

  HaosOverride? getEntityOverride(String entityId) =>
      state.dashboard.entityOverrides[entityId];

  HaosOverride? getRowOverride(HaosCard card, String entityId) =>
      card.rows?[entityId];

  /// 写入实体级覆盖（与 Web setEntityOverride 一致：合并 patch 并清理空字段）。
  void setEntityOverride(String entityId, HaosOverride? patch) {
    updateDashboard((draft) {
      if (patch == null) {
        draft.entityOverrides.remove(entityId);
        return;
      }
      final prev = draft.entityOverrides[entityId];
      final merged = HaosOverride(
        name: patch.name ?? prev?.name,
        icon: patch.icon ?? prev?.icon,
      );
      final cleaned = cleanOverride(merged);
      if (cleaned != null) {
        draft.entityOverrides[entityId] = cleaned;
      } else {
        draft.entityOverrides.remove(entityId);
      }
    });
  }

  void removeEntityOverride(String entityId) {
    updateDashboard((draft) {
      draft.entityOverrides.remove(entityId);
    });
  }

  /// 执行实体动作：成功返回 null，失败返回错误文案（UI 负责提示）。
  Future<String?> runAction(
    String entityId,
    String action, [
    dynamic value,
    String fallback = '',
  ]) async {
    try {
      await _api.postEntityAction(entityId, action, value);
      return null;
    } on HaosApiException catch (e) {
      return e.message.isNotEmpty ? e.message : fallback;
    } catch (e) {
      return fallback.isNotEmpty ? fallback : '$e';
    }
  }

  void _teardown() {
    _emptyRefetchTimer?.cancel();
    _emptyRefetchTimer = null;
    disconnectSocket();
    _saveQueue.dispose();
  }
}

/// keep-alive（非 autoDispose）：登录后即由应用壳实例化并常驻后台，保持
/// HA WS 连接与卡片状态实时；离开 HAOS 页面不断连，登出/换库时重置。
final haosControllerProvider = NotifierProvider<HaosController, HaosState>(
  HaosController.new,
);
