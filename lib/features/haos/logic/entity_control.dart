// HAOS 实体控件能力判定（纯函数，镜像 Web 端 entityControl.ts）。
// 后端仍会做二次校验；客户端只负责「该显示什么」与参数范围提示。
import '../models/haos_models.dart';

class NumberRange {
  const NumberRange({required this.min, required this.max, required this.step});

  final double min;
  final double max;
  final double step;
}

class EntityCapabilities {
  EntityCapabilities();

  bool toggle = false;
  bool push = false;
  String pushAction = '';
  bool brightness = false;
  bool colorTemp = false;
  bool color = false;
  bool temperature = false;
  NumberRange temperatureRange = const NumberRange(min: 7, max: 35, step: 0.5);
  List<String> hvacModes = <String>[];
  List<String> fanModes = <String>[];
  List<String> presetModes = <String>[];
  bool cover = false;
  bool coverPosition = false;
  bool media = false;
  List<String> mediaSources = <String>[];
  bool volume = false;
  bool mute = false;
  bool lock = false;
  bool number = false;
  NumberRange numberRange = const NumberRange(min: 0, max: 100, step: 1);
  List<String> selectOptions = <String>[];
  bool text = false;
  double textMax = 255;
  bool fanPercentage = false;
}

const Set<String> simpleToggleDomains = <String>{
  'switch',
  'input_boolean',
  'automation',
  'fan',
  'humidifier',
  'siren',
  'remote',
  'group',
};

/// 明确只读、绝不显示通用开关的域。
const Set<String> readonlyDomains = <String>{
  'sensor',
  'binary_sensor',
  'camera',
  'zone',
  'person',
  'device_tracker',
  'sun',
  'weather',
  'update',
  'event',
  'notify',
  'calendar',
  'todo',
  'tts',
  'stt',
  'conversation',
  'image',
  'tag',
};

List<String> _strArray(dynamic value) {
  if (value is! List) return <String>[];
  return value.whereType<String>().toList();
}

double _numberOr(dynamic value, double fallback) {
  if (value is num) return value.toDouble();
  return fallback;
}

List<String> _colorModes(HaEntity entity) {
  final modes = _strArray(entity.attributes['supported_color_modes']);
  if (modes.isNotEmpty) return modes;
  final legacy = entity.attributes['supported_features'];
  if (legacy is num) {
    final list = <String>[];
    final v = legacy.toInt();
    if (v & 16 != 0) list.add('color_temp');
    if (v & 1 != 0) list.add('hs');
    return list;
  }
  return <String>[];
}

EntityCapabilities getEntityCapabilities(
  HaEntity entity, [
  List<String> toggleDomains = const <String>[],
]) {
  final attrs = entity.attributes;
  final domain = entity.domain;
  final cap = EntityCapabilities();
  cap.temperatureRange = NumberRange(
    min: _numberOr(attrs['min_temp'], 7),
    max: _numberOr(attrs['max_temp'], 35),
    step: _numberOr(attrs['target_temp_step'], 0.5),
  );
  cap.hvacModes = _strArray(attrs['hvac_modes']);
  cap.fanModes = _strArray(attrs['fan_modes']);
  cap.presetModes = _strArray(attrs['preset_modes']);
  cap.mediaSources = _strArray(attrs['source_list']);
  cap.numberRange = NumberRange(
    min: _numberOr(attrs['min'], 0),
    max: _numberOr(attrs['max'], 100),
    step: _numberOr(attrs['step'], 1),
  );
  cap.selectOptions = _strArray(attrs['options']);
  cap.textMax = _numberOr(attrs['max'], 255);

  if (simpleToggleDomains.contains(domain)) {
    cap.toggle = true;
    if (domain == 'fan') {
      cap.fanPercentage =
          attrs['percentage'] is num || attrs['percentage_step'] is num;
    }
    return cap;
  }

  switch (domain) {
    case 'light':
      final modes = _colorModes(entity);
      cap.toggle = true;
      cap.brightness =
          attrs['brightness'] is num ||
          modes.isNotEmpty ||
          attrs['supported_features'] != null;
      cap.colorTemp =
          modes.contains('color_temp') ||
          attrs['min_color_temp_kelvin'] is num ||
          attrs['max_color_temp_kelvin'] is num ||
          attrs['color_temp_kelvin'] is num;
      cap.color = modes.any(
        (m) => const <String>{'hs', 'xy', 'rgb', 'rgbw', 'rgbww'}.contains(m),
      );
      return cap;
    case 'climate':
      cap.temperature = true;
      return cap;
    case 'cover':
      cap.cover = true;
      cap.coverPosition =
          attrs['current_position'] is num ||
          attrs['supported_features'] != null;
      return cap;
    case 'media_player':
      cap.media = true;
      cap.volume =
          attrs['volume_level'] is num || attrs['supported_features'] != null;
      cap.mute =
          attrs['is_volume_muted'] is bool ||
          attrs['supported_features'] != null;
      return cap;
    case 'lock':
      cap.lock = true;
      return cap;
    case 'scene':
      cap.push = true;
      cap.pushAction = 'activate';
      return cap;
    case 'script':
      cap.push = true;
      cap.pushAction = 'run';
      return cap;
    case 'button':
    case 'input_button':
      cap.push = true;
      cap.pushAction = 'press';
      return cap;
    case 'number':
    case 'input_number':
      cap.number = true;
      return cap;
    case 'select':
    case 'input_select':
      return cap;
    case 'text':
    case 'input_text':
      cap.text = true;
      return cap;
    default:
      if (!readonlyDomains.contains(domain) &&
          toggleDomains.contains(domain)) {
        cap.toggle = true;
      }
      return cap;
  }
}

/// 按钮卡点击时触发的「主操作」；返回 null 表示该实体没有可触发动作。
String? getPrimaryAction(HaEntity entity) {
  final domain = entity.domain;
  if (domain == 'scene') return 'activate';
  if (domain == 'script') return 'run';
  if (domain == 'button' || domain == 'input_button') return 'press';
  if (domain == 'lock') return entity.state == 'locked' ? 'unlock' : 'lock';
  if (domain == 'light' || simpleToggleDomains.contains(domain)) {
    return 'toggle';
  }
  if (domain == 'media_player') return 'media_play_pause';
  if (domain == 'cover') {
    return entity.state == 'open' ? 'close_cover' : 'open_cover';
  }
  if (domain == 'climate' ||
      domain == 'select' ||
      domain == 'input_select' ||
      domain == 'text' ||
      domain == 'input_text') {
    return null;
  }
  if (readonlyDomains.contains(domain)) return null;
  return 'toggle';
}

/// 图标墙点击主操作（对齐 HA 按钮卡片「点击=切换状态」语义）。
String? getIconWallAction(
  HaEntity entity, [
  List<String> toggleDomains = const <String>[],
]) {
  final domain = entity.domain;
  if (readonlyDomains.contains(domain)) return null;
  if (domain == 'scene') return 'activate';
  if (domain == 'script') return 'run';
  if (domain == 'button' || domain == 'input_button') return 'press';
  if (domain == 'lock') return entity.state == 'locked' ? 'unlock' : 'lock';
  if (domain == 'cover') {
    return entity.state == 'open' ? 'close_cover' : 'open_cover';
  }
  if (domain == 'select' || domain == 'input_select') return 'select_next';
  if (domain == 'number' ||
      domain == 'input_number' ||
      domain == 'text' ||
      domain == 'input_text') {
    return null;
  }
  if (simpleToggleDomains.contains(domain) ||
      domain == 'light' ||
      domain == 'media_player' ||
      domain == 'climate') {
    return 'toggle';
  }
  return toggleDomains.contains(domain) ? 'toggle' : null;
}

class RgbPreset {
  const RgbPreset(this.key, this.rgb);

  final String key;
  final List<int> rgb;
}

const List<RgbPreset> rgbPresets = <RgbPreset>[
  RgbPreset('red', <int>[246, 44, 85]),
  RgbPreset('orange', <int>[252, 94, 37]),
  RgbPreset('yellow', <int>[248, 191, 40]),
  RgbPreset('green', <int>[107, 171, 69]),
  RgbPreset('cyan', <int>[34, 211, 238]),
  RgbPreset('blue', <int>[77, 141, 255]),
  RgbPreset('purple', <int>[201, 52, 225]),
  RgbPreset('pink', <int>[240, 86, 114]),
];
