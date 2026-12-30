// HAOS MDI 图标注册表：懒加载 @mdi/font（v7.4.47）字体与名称→码点表，
// 与 Web 端 @iconify-json/mdi 同命名（mdi:kebab-case）。
//
// 为什么用「运行时 FontLoader + Text 字形」而不是 IconData：
// 图标名来自后端仪表板 JSON（动态），构造非常量 IconData 会让 release 构建的
// --tree-shake-icons 直接报错；用 Text(String.fromCharCode) 渲染可绕开该限制，
// 且不依赖第三方图标包的 7000+ getter 源码。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

class MdiRegistry {
  MdiRegistry._();

  static const String fontFamily = 'MaterialDesignIcons';
  static const String _assetFont =
      'assets/haos/materialdesignicons-webfont.ttf';
  static const String _assetMap = 'assets/haos/mdi_icons.json';
  static const String _recentKey = 'haos_recent_icons';
  static const int maxRecent = 20;

  static Map<String, int>? _codepoints;
  static List<String> _sortedNames = const <String>[];
  static bool _loading = false;
  static String _error = '';
  static Future<void>? _future;

  /// 加载状态版本号（加载完成/失败时 +1），供图标组件监听重建。
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  static bool get isLoaded => _codepoints != null;
  static String get error => _error;
  static List<String> get allNames => _sortedNames;

  /// 加载字体与码点表（幂等；失败允许下次重试）。
  static Future<void> ensureLoaded() async {
    if (_codepoints != null) return;
    if (_loading) {
      await _future;
      return;
    }
    _loading = true;
    _future = () async {
      try {
        final bytes = await rootBundle.load(_assetFont);
        final loader = FontLoader(fontFamily)
          ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
        await loader.load();
        final raw = await rootBundle.loadString(_assetMap);
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final map = <String, int>{};
          decoded.forEach((k, v) {
            if (v is num) map['$k'] = v.toInt();
          });
          _codepoints = map;
          _sortedNames = map.keys.toList()..sort();
          _error = '';
        } else {
          _error = 'invalid mdi icon map';
        }
      } catch (e) {
        _error = '$e';
      } finally {
        _loading = false;
        version.value = version.value + 1;
      }
    }();
    await _future;
  }

  static String stripPrefix(String icon) {
    final s = icon.trim();
    if (s.startsWith('mdi:')) return s.substring(4);
    if (s.startsWith('mdi-')) return s.substring(4);
    return s;
  }

  /// 取图标字形字符（未加载/不存在返回 null）。
  static String? glyphFor(String icon) {
    final map = _codepoints;
    if (map == null || icon.isEmpty) return null;
    final code = map[stripPrefix(icon)];
    if (code == null) return null;
    return String.fromCharCode(code);
  }

  static bool hasIcon(String icon) {
    final map = _codepoints;
    if (map == null || icon.isEmpty) return false;
    return map.containsKey(stripPrefix(icon));
  }

  static Future<List<String>> getRecentIcons() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_recentKey) ?? const <String>[];
      return list.where((x) => x.startsWith('mdi:')).take(maxRecent).toList();
    } catch (_) {
      return const <String>[];
    }
  }

  static Future<void> pushRecentIcon(String icon) async {
    if (!icon.startsWith('mdi:')) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cur = prefs.getStringList(_recentKey) ?? const <String>[];
      final next = <String>[
        icon,
        ...cur.where((x) => x != icon),
      ].take(maxRecent).toList();
      await prefs.setStringList(_recentKey, next);
    } catch (_) {
      // 忽略存储失败
    }
  }
}
