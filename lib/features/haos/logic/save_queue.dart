// HAOS 自动保存队列（纯逻辑，镜像 Web 端 saveQueue.ts）：
// 300ms 防抖、单飞行请求、再次变更自动补发、冲突(409)后阻塞自动保存直到重新加载、
// 失败保留 pending 可手动重试。
import 'dart:async';

import '../models/haos_models.dart';

class SavePayload {
  const SavePayload({required this.version, required this.dashboard});

  final int version;
  final HaosDashboard dashboard;
}

class SaveOutcome {
  const SaveOutcome.ok(this.version)
    : ok = true,
      conflict = false,
      currentVersion = null,
      error = '';

  const SaveOutcome.conflict(this.currentVersion)
    : ok = false,
      conflict = true,
      version = null,
      error = '';

  const SaveOutcome.error(this.error)
    : ok = false,
      conflict = false,
      version = null,
      currentVersion = null;

  final bool ok;
  final bool conflict;
  final int? version;
  final int? currentVersion;
  final String error;
}

enum SaveState { idle, saving, saved, error }

class SaveEvent {
  const SaveEvent(
    this.state, {
    this.conflict = false,
    this.currentVersion,
    this.error = '',
  });

  final SaveState state;
  final bool conflict;
  final int? currentVersion;
  final String error;
}

class SaveQueue {
  SaveQueue({
    int delayMs = 300,
    required this.getVersion,
    required this.getDashboard,
    required this.save,
    this.onState,
    this.onVersion,
  }) : _delayMs = delayMs;

  final int _delayMs;
  final int Function() getVersion;
  final HaosDashboard Function() getDashboard;
  final Future<SaveOutcome> Function(SavePayload payload) save;
  final void Function(SaveEvent event)? onState;
  final void Function(int version)? onVersion;

  Timer? _timer;
  bool _pending = false;
  Future<void>? _running;
  bool _blocked = false;
  bool _disposed = false;

  /// 标记有改动 → 防抖后触发保存。冲突阻塞期间忽略。
  void schedule() {
    if (_blocked || _disposed) return;
    _pending = true;
    _timer?.cancel();
    _timer = Timer(Duration(milliseconds: _delayMs), () {
      _timer = null;
      unawaited(flush());
    });
  }

  /// 立即落盘（等待当前/后续保存完成）。
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (_blocked || _disposed) return;
    if (_running != null) {
      await _running;
      if (_pending && !_blocked && !_disposed) return flush();
      return;
    }
    if (!_pending) return;
    final run = () async {
      while (_pending && !_blocked && !_disposed) {
        _pending = false;
        onState?.call(const SaveEvent(SaveState.saving));
        SaveOutcome outcome;
        try {
          outcome = await save(
            SavePayload(version: getVersion(), dashboard: getDashboard()),
          );
        } catch (e) {
          outcome = SaveOutcome.error('$e');
        }
        if (outcome.ok) {
          onVersion?.call(outcome.version ?? getVersion());
          onState?.call(const SaveEvent(SaveState.saved));
        } else if (outcome.conflict) {
          _blocked = true;
          _pending = false;
          onState?.call(
            SaveEvent(
              SaveState.error,
              conflict: true,
              currentVersion: outcome.currentVersion,
            ),
          );
          return;
        } else {
          _pending = false;
          onState?.call(SaveEvent(SaveState.error, error: outcome.error));
          return;
        }
      }
    }();
    _running = run;
    try {
      await run;
    } finally {
      _running = null;
    }
  }

  /// 保存失败后手动重试。
  Future<void> retry() {
    if (_blocked || _disposed) return Future<void>.value();
    _pending = true;
    return flush();
  }

  /// 重新加载仪表板后解除冲突阻塞并丢弃排队中的保存。
  void reset() {
    _timer?.cancel();
    _timer = null;
    _pending = false;
    _blocked = false;
  }

  /// 仅解除冲突阻塞（不自动重发）。
  void unblock() {
    _blocked = false;
  }

  bool get isBlocked => _blocked;
  bool get hasPending => _pending || _timer != null || _running != null;

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _pending = false;
  }
}
