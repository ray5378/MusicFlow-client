import 'package:flutter/foundation.dart' show kReleaseMode, visibleForTesting;
import 'package:musicflow_client/core/utils/logger.dart';

/// 启动耗时链路打点（BOOT trace）。
///
/// 设计约束（见 docs/性能优化任务清单.md PF-1 / docs/startup-connect-latency.md Opt-8）：
/// - 只在 `main()` 最早期调用一次 [start]，其余阶段用 [markOnce] 挂点；
/// - 不引入任何启动期同步 IO / 额外 await，只碰内存里的 [Stopwatch] 与定长列表；
/// - 输出格式固定为 `stage=<name> cost=<ms>ms`，经 `Logger` 的 `BOOT` tag 写出；
/// - 调试构建（非 release）默认输出到控制台；发布构建仅在用户开启日志开关后
///   才进入日志缓冲（开关晚于打点时先暂存，开关打开后 [flushPending] 补发）。
class BootTrace {
  BootTrace._();

  /// 启动打点日志 tag（与 [Logger] 的调试构建放行约定一致）。
  static const String tag = 'BOOT';

  /// 开关打开前的缓冲上限：一次启动只应有 <= 8 条时间线，防止异常刷爆内存。
  static const int _maxPending = 16;

  static final Stopwatch _clock = Stopwatch();
  static bool _started = false;
  static final List<String> _pending = <String>[];
  static final Set<String> _once = <String>{};

  static bool get _canEmitNow => !kReleaseMode || Logger.loggingEnabled;

  static void _ensureStarted() {
    if (_started) return;
    _started = true;
    _clock.start();
  }

  /// 启动计时并记录 `main` 阶段（在 `main()` 最早期调用）。
  static void start() {
    if (_started) return;
    _ensureStarted();
    // 开关晚于启动时，Logger 一旦被启用就补发启动期缓冲。
    Logger.onLoggingEnabledChanged = flushPending;
    _emit('main');
  }

  /// 记录一个阶段（同一阶段可重复记录）。
  static void mark(String stage) {
    _ensureStarted();
    _emit(stage);
  }

  /// 记录一个只应出现一次的阶段（冷启动时间线去重，心跳重注册等不重复打点）。
  static void markOnce(String stage) {
    if (!_once.add(stage)) return;
    mark(stage);
  }

  /// 把开关打开前暂存的打点补发给 Logger。
  static void flushPending() {
    if (_pending.isEmpty || !_canEmitNow) return;
    final lines = List<String>.of(_pending);
    _pending.clear();
    for (final line in lines) {
      Logger.infoWithTag(tag, line);
    }
  }

  static void _emit(String stage) {
    final line = 'stage=$stage cost=${_clock.elapsedMilliseconds}ms';
    if (_canEmitNow) {
      Logger.infoWithTag(tag, line);
      return;
    }
    if (_pending.length < _maxPending) {
      _pending.add(line);
    }
  }

  /// 仅测试使用：复位内部状态，避免用例间互相污染。
  @visibleForTesting
  static void resetForTesting() {
    _clock.reset();
    _started = false;
    _pending.clear();
    _once.clear();
    Logger.onLoggingEnabledChanged = null;
  }
}
