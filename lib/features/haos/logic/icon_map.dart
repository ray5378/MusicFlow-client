// HAOS 图标映射（纯函数，镜像 Web 端 iconMap.ts）：默认域图标、device_class 图标、
// hass→mdi 近似映射、图标/名称覆盖优先级解析。
import '../models/haos_models.dart';

final RegExp haosMdiRe = RegExp(r'^mdi:[a-z0-9-]+$');

const Map<String, String> domainIcons = <String, String>{
  'light': 'mdi:lightbulb',
  'switch': 'mdi:toggle-switch',
  'input_boolean': 'mdi:toggle-switch',
  'automation': 'mdi:robot',
  'fan': 'mdi:fan',
  'humidifier': 'mdi:air-humidifier',
  'siren': 'mdi:alarm-light',
  'remote': 'mdi:remote',
  'group': 'mdi:home-group',
  'climate': 'mdi:thermostat',
  'scene': 'mdi:palette',
  'script': 'mdi:script-text',
  'button': 'mdi:gesture-tap-button',
  'input_button': 'mdi:gesture-tap-button',
  'cover': 'mdi:window-shutter',
  'media_player': 'mdi:speaker',
  'camera': 'mdi:video',
  'lock': 'mdi:lock',
  'sensor': 'mdi:eye',
  'binary_sensor': 'mdi:checkbox-marked-circle-outline',
  'number': 'mdi:ray-vertex',
  'input_number': 'mdi:ray-vertex',
  'select': 'mdi:format-list-bulleted',
  'input_select': 'mdi:format-list-bulleted',
  'text': 'mdi:form-textbox',
  'input_text': 'mdi:form-textbox',
  'person': 'mdi:account',
  'device_tracker': 'mdi:account',
  'zone': 'mdi:map-marker-radius',
  'sun': 'mdi:white-balance-sunny',
  'weather': 'mdi:weather-partly-cloudy',
  'update': 'mdi:package-up',
  'event': 'mdi:calendar-star',
  'water_heater': 'mdi:water-boiler',
  'counter': 'mdi:counter',
  'input_datetime': 'mdi:calendar-clock',
  'notify': 'mdi:bell',
  'vacuum': 'mdi:robot-vacuum',
  'valve': 'mdi:valve',
  'calendar': 'mdi:calendar',
  'todo': 'mdi:format-list-checks',
};

const Map<String, String> deviceClassIcons = <String, String>{
  'temperature': 'mdi:thermometer',
  'humidity': 'mdi:water-percent',
  'illuminance': 'mdi:brightness-5',
  'battery': 'mdi:battery',
  'power': 'mdi:flash',
  'energy': 'mdi:lightning-bolt',
  'voltage': 'mdi:sine-wave',
  'current': 'mdi:current-ac',
  'pressure': 'mdi:gauge',
  'co2': 'mdi:molecule-co2',
  'pm25': 'mdi:blur',
  'motion': 'mdi:motion-sensor',
  'occupancy': 'mdi:home-account',
  'presence': 'mdi:account-check',
  'door': 'mdi:door',
  'window': 'mdi:window-closed-variant',
  'garage_door': 'mdi:garage',
  'opening': 'mdi:window-open-variant',
  'moisture': 'mdi:water-alert',
  'smoke': 'mdi:smoke-detector',
  'gas': 'mdi:gas-cylinder',
  'carbon_monoxide': 'mdi:molecule-co',
  'lock': 'mdi:lock',
  'connectivity': 'mdi:wifi',
  'plug': 'mdi:power-plug',
  'switch': 'mdi:toggle-switch',
  'signal_strength': 'mdi:signal',
  'sound': 'mdi:volume-high',
  'problem': 'mdi:alert-circle',
  'timestamp': 'mdi:clock-outline',
  'duration': 'mdi:timer-outline',
};

const Map<String, String> hassIconMap = <String, String>{
  'hass:lightbulb': 'mdi:lightbulb',
  'hass:lightbulb-on': 'mdi:lightbulb-on',
  'hass:ceiling-light': 'mdi:ceiling-light',
  'hass:floor-lamp': 'mdi:floor-lamp',
  'hass:lamp': 'mdi:lamp',
  'hass:toggle-switch': 'mdi:toggle-switch',
  'hass:toggle-switch-off': 'mdi:toggle-switch-off',
  'hass:thermostat': 'mdi:thermostat',
  'hass:palette': 'mdi:palette',
  'hass:window-shutter': 'mdi:window-shutter',
  'hass:window-shutter-open': 'mdi:window-shutter-open',
  'hass:speaker': 'mdi:speaker',
  'hass:television': 'mdi:television',
  'hass:cctv': 'mdi:cctv',
  'hass:video': 'mdi:video',
  'hass:lock': 'mdi:lock',
  'hass:lock-open': 'mdi:lock-open',
  'hass:fan': 'mdi:fan',
  'hass:script-text': 'mdi:script-text',
  'hass:gesture-tap-button': 'mdi:gesture-tap-button',
  'hass:facebook': 'mdi:facebook',
  'hass:home': 'mdi:home',
  'hass:home-assistant': 'mdi:home-assistant',
};

/// 规范化外部传入的图标名：只接受 `mdi:<name>`；`hass:` 走近似表；其它返回 null。
String? normalizeIconRef(dynamic raw) {
  if (raw is! String) return null;
  final value = raw.trim();
  if (value.isEmpty) return null;
  if (haosMdiRe.hasMatch(value)) return value;
  if (value.startsWith('hass:')) return hassIconMap[value];
  if (value.startsWith('mdi-')) {
    final candidate = 'mdi:${value.substring(4)}';
    return haosMdiRe.hasMatch(candidate) ? candidate : null;
  }
  return null;
}

String domainDefaultIcon(HaEntity entity) {
  final domain = entity.domain;
  final attrs = entity.attributes;
  final deviceClass = attrs['device_class'] is String
      ? attrs['device_class'] as String
      : '';
  if (domain == 'sensor' || domain == 'binary_sensor') {
    final dcIcon = deviceClassIcons[deviceClass];
    if (dcIcon != null) {
      if (domain == 'binary_sensor') {
        if (entity.state == 'on' && deviceClass == 'door') {
          return 'mdi:door-open';
        }
        if (entity.state == 'off' && deviceClass == 'door') {
          return 'mdi:door-closed';
        }
      }
      return dcIcon;
    }
    return domainIcons[domain] ?? 'mdi:home';
  }
  final on = entity.state == 'on';
  if (domain == 'light') return on ? 'mdi:lightbulb-on' : 'mdi:lightbulb';
  if (domain == 'switch' || domain == 'input_boolean') {
    return on ? 'mdi:toggle-switch' : 'mdi:toggle-switch-off';
  }
  if (domain == 'fan') return on ? 'mdi:fan' : 'mdi:fan-off';
  if (domain == 'lock') {
    return entity.state == 'locked' ? 'mdi:lock' : 'mdi:lock-open';
  }
  if (domain == 'cover') {
    if (entity.state == 'open') return 'mdi:window-shutter-open';
    return 'mdi:window-shutter';
  }
  return domainIcons[domain] ?? 'mdi:home';
}

/// 图标优先级：卡片级覆盖(rows) > 实体级自定义(entityOverrides) >
/// HA attributes.icon > 默认域/device_class 图标。
String resolveEntityIcon(
  HaEntity entity, {
  HaosOverride? row,
  HaosOverride? entityOverride,
}) {
  final rowIcon = normalizeIconRef(row?.icon);
  if (rowIcon != null) return rowIcon;
  final entityIcon = normalizeIconRef(entityOverride?.icon);
  if (entityIcon != null) return entityIcon;
  final attrIcon = normalizeIconRef(entity.attributes['icon']);
  if (attrIcon != null) return attrIcon;
  return domainDefaultIcon(entity);
}

/// 名称优先级：卡片级覆盖 > 实体级自定义 > HA 名称 > entity_id。
String resolveEntityName(
  HaEntity entity, {
  HaosOverride? row,
  HaosOverride? entityOverride,
}) {
  final rowName = (row?.name ?? '').trim();
  if (rowName.isNotEmpty) return rowName;
  final entityName = (entityOverride?.name ?? '').trim();
  if (entityName.isNotEmpty) return entityName;
  final haName = entity.name.trim();
  if (haName.isNotEmpty) return haName;
  return entity.entityId;
}

/// 实体级/卡片级覆盖里是否还存在有效字段（用于决定是否删除空对象）。
HaosOverride? cleanOverride(HaosOverride raw) {
  final out = HaosOverride();
  final name = (raw.name ?? '').trim();
  if (name.isNotEmpty) out.name = name;
  final icon = raw.icon ?? '';
  if (haosMdiRe.hasMatch(icon)) out.icon = icon;
  if (out.name == null && out.icon == null) return null;
  return out;
}
