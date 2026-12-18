import 'dart:isolate';

/// 单页解析交给后台 isolate 的条数阈值（PF-4）。
///
/// 低于该阈值时直接在主 isolate 解析：12 条级搜索页/小分页的解析成本
/// 远小于一次 isolate 调度（约 1ms 级），放后台反而更慢，还会在搜索输入时
/// 制造额外的调度抖动；达到阈值（如整库分页 2000 条）才进后台 isolate，
/// 避免大页解析阻塞 UI 线程。
const int kParseIsolateThreshold = 200;

/// 按条数阈值调度列表解析（返回值类型 [R] 可为列表或 record）。
///
/// - `items.length < isolateThreshold`：当前 isolate 就地解析（同步返回）；
/// - 否则：[Isolate.run] 在后台 isolate 解析并回传结果（Flutter `compute`
///   在原生平台走的就是 `Isolate.run` 等价路径）。
Future<R> parseListWithThreshold<R>(
  List<dynamic> items,
  R Function(List<dynamic>) parse, {
  int isolateThreshold = kParseIsolateThreshold,
}) async {
  if (items.length < isolateThreshold) {
    return parse(items);
  }
  return Isolate.run(() => parse(items));
}
