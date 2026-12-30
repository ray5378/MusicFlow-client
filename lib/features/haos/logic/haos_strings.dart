import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// HAOS 模块文案（与 Web 端 haos.* 文案完全同源，导出为 assets/haos/haos_i18n.json）。
///
/// 键名与 Web i18n 一致（如 `haos.title`，导出 JSON 时去掉了 `haos.` 前缀）；
/// 页面通过 [load] 按当前语言加载，Widget 显式持有实例以便测试注入。
class HaosStrings {
  HaosStrings(this.values);

  final Map<String, String> values;

  static final Map<String, Map<String, String>> _cache =
      <String, Map<String, String>>{};

  static String normalizeLang(String? lang) {
    return (lang ?? '').toLowerCase().startsWith('en') ? 'en' : 'zh';
  }

  static Future<HaosStrings> load(String? lang) async {
    final code = normalizeLang(lang);
    var map = _cache[code];
    if (map == null) {
      final raw = await rootBundle.loadString('assets/haos/haos_i18n.json');
      final data = jsonDecode(raw);
      final src = data is Map ? data[code] : null;
      final out = <String, String>{};
      if (src is Map) {
        src.forEach((k, v) => out['$k'] = '$v');
      }
      map = out;
      _cache[code] = out;
    }
    return HaosStrings(map);
  }

  static String _normalizeKey(String key) {
    return key.startsWith('haos.') ? key.substring(5) : key;
  }

  /// 是否存在该文案键（调用方传入带或不带 `haos.` 前缀均可）。
  bool has(String key) {
    return values.containsKey(_normalizeKey(key));
  }

  String t(String key, [Map<String, String>? params]) {
    var s = values[_normalizeKey(key)] ?? key;
    if (params != null) {
      params.forEach((k, v) {
        s = s.replaceAll('{$k}', v);
      });
    }
    return s;
  }
}
