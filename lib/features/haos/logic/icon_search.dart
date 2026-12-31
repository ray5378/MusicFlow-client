// HAOS 图标搜索辅助（纯函数，镜像 Web 端 iconSearch.ts）。
import '../models/haos_models.dart';
import 'icon_map.dart';

/// 在 MDI 名称列表中按英文关键词搜索：前缀命中优先，其次包含命中。
List<String> searchIconNames(
  List<String> names,
  String query, {
  int limit = 160,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return <String>[];
  final prefix = <String>[];
  final contains = <String>[];
  for (final n in names) {
    if (n.startsWith(q)) {
      prefix.add(n);
      if (prefix.length + contains.length >= limit * 2) break;
    } else if (n.contains(q)) {
      if (contains.length < limit) contains.add(n);
    }
  }
  prefix.sort((a, b) {
    final c = a.length.compareTo(b.length);
    return c != 0 ? c : a.compareTo(b);
  });
  return <String>[...prefix, ...contains].take(limit).toList();
}

const Map<String, List<String>> _domainExtraIcons = <String, List<String>>{
  'light': <String>[
    'lightbulb',
    'lightbulb-on',
    'lightbulb-outline',
    'ceiling-light',
    'floor-lamp',
    'lamp',
    'desk-lamp',
    'wall-sconce',
    'chandelier',
    'led-strip',
    'light-switch',
    'brightness-6',
  ],
  'switch': <String>[
    'toggle-switch',
    'toggle-switch-off',
    'power',
    'power-plug',
    'light-switch',
    'electric-switch',
  ],
  'fan': <String>['fan', 'fan-off', 'ceiling-fan', 'air-conditioner'],
  'climate': <String>[
    'thermostat',
    'home-thermometer',
    'fire',
    'snowflake',
    'air-conditioner',
    'radiator',
    'water-boiler',
  ],
  'scene': <String>[
    'palette',
    'movie-open',
    'party-popper',
    'bed',
    'sofa',
    'coffee',
    'weather-night',
    'run',
  ],
  'cover': <String>[
    'window-shutter',
    'window-shutter-open',
    'window-open-variant',
    'window-closed-variant',
    'garage',
    'curtains',
    'blinds',
  ],
  'media_player': <String>[
    'speaker',
    'television',
    'cast',
    'music',
    'radio',
    'amplifier',
    'speaker-wireless',
  ],
  'camera': <String>['video', 'cctv', 'webcam', 'camera', 'video-outline'],
  'lock': <String>['lock', 'lock-open', 'door-closed-lock', 'shield-lock'],
  'sensor': <String>[
    'eye',
    'gauge',
    'thermometer',
    'water-percent',
    'flash',
    'battery',
    'brightness-5',
    'molecule-co2',
    'motion-sensor',
  ],
  'binary_sensor': <String>[
    'checkbox-marked-circle-outline',
    'motion-sensor',
    'door',
    'window-closed-variant',
    'smoke-detector',
    'water-alert',
  ],
  'number': <String>['ray-vertex', 'counter', 'numeric', 'timer-outline'],
  'input_number': <String>['ray-vertex', 'counter', 'numeric', 'timer-outline'],
  'select': <String>['format-list-bulleted', 'format-list-checks', 'menu-down'],
  'input_select': <String>[
    'format-list-bulleted',
    'format-list-checks',
    'menu-down',
  ],
  'text': <String>['form-textbox', 'form-textarea', 'pencil'],
  'input_text': <String>['form-textbox', 'form-textarea', 'pencil'],
  'script': <String>['script-text', 'script', 'play-circle'],
  'button': <String>['gesture-tap-button', 'gesture-tap', 'button-cursor'],
  'automation': <String>['robot', 'auto-mode', 'play-circle'],
  'person': <String>['account', 'account-home', 'account-switch'],
  'weather': <String>[
    'weather-partly-cloudy',
    'weather-sunny',
    'weather-rainy',
    'weather-cloudy',
  ],
};

/// 当前实体域的推荐图标（domainDefaultIcon 优先 + 同域常用）。
List<String> recommendIconsFor({HaEntity? entity, String domain = ''}) {
  final dom = entity?.domain.isNotEmpty == true ? entity!.domain : domain;
  final out = <String>[];
  void push(String name) {
    final full = name.startsWith('mdi:') ? name : 'mdi:$name';
    if (!out.contains(full)) out.add(full);
  }

  if (entity != null) push(domainDefaultIcon(entity));
  for (final icon in _domainExtraIcons[dom] ?? const <String>[]) {
    push(icon);
  }
  if (out.isEmpty) {
    for (final icon in const <String>[
      'home',
      'home-assistant',
      'devices',
      'shape',
      'view-dashboard',
      'lightbulb',
      'toggle-switch',
      'thermostat',
    ]) {
      push(icon);
    }
  }
  return out;
}
