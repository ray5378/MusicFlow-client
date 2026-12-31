import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/data/sources/local_storage.dart';

/// HAOS 入口开关（客户端本地，默认关闭）：仅控制首页分类栏 / 宽屏侧栏 / 抽屉里
/// HAOS 入口是否出现；不影响服务端 HAOS 插件本身的启停。设置页切换后即时生效。
class HaosEntryNotifier extends AsyncNotifier<bool> {
  static const String _logTag = 'HAOS_ENTRY';

  @override
  Future<bool> build() async {
    try {
      return await LocalStorage.getHaosEntryEnabled();
    } catch (e) {
      Logger.warnWithTag(_logTag, 'failed to read haos entry flag', e);
      return false;
    }
  }

  Future<void> setEnabled(bool value) async {
    state = AsyncData(value);
    try {
      await LocalStorage.setHaosEntryEnabled(value);
    } catch (e) {
      Logger.warnWithTag(_logTag, 'failed to save haos entry flag', e);
    }
  }
}

final haosEntryEnabledProvider = AsyncNotifierProvider<HaosEntryNotifier, bool>(
  HaosEntryNotifier.new,
);

/// 同步读取当前开关（未加载完成时按关闭处理，入口默认不出现）。
///
/// 用 `select` 只订阅「解析后的布尔值」：异步首帧 loading→data(false) 时选中值
/// 仍为 false，不会触发依赖方（首页分类栏/侧栏/抽屉）多余重建（否则测试环境
/// 会在首帧后补一次重建，留下动画定时器导致 Timer still pending）。
bool haosEntryVisible(WidgetRef ref) {
  return ref.watch(
    haosEntryEnabledProvider.select((v) => v.valueOrNull ?? false),
  );
}
