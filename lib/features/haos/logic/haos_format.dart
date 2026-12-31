// HAOS 实体显示格式化（纯函数，镜像 Web 端 format.ts）。
import '../models/haos_models.dart';
import 'haos_strings.dart';

const Set<String> _simpleOnOffDomains = <String>{
  'switch',
  'input_boolean',
  'automation',
  'fan',
  'humidifier',
  'siren',
  'remote',
  'group',
  'light',
};

/// 仅 `unavailable` 视为不可用（灰显/禁用控件）。
bool isEntityUnavailable(HaEntity entity) => entity.state == 'unavailable';

bool isEntityActive(HaEntity entity) {
  final s = entity.state;
  return s == 'on' || s == 'open' || s == 'playing' || s == 'locked';
}

/// 状态着色语义：on / off / unavailable / 传感器按 device_class。
String stateTone(HaEntity entity) {
  if (isEntityUnavailable(entity)) return 'unavailable';
  if (entity.state == 'unknown') return 'neutral';
  if (entity.domain == 'sensor' || entity.domain == 'binary_sensor') {
    final dc = entity.attributes['device_class'] is String
        ? entity.attributes['device_class'] as String
        : '';
    if (dc == 'temperature') return 'temperature';
    if (dc == 'humidity') return 'humidity';
    if (dc == 'battery') return 'battery';
    if (dc == 'illuminance') return 'illuminance';
    if (entity.domain == 'binary_sensor') {
      return entity.state == 'on' ? 'on' : 'off';
    }
    return 'sensor';
  }
  if (entity.domain == 'cover') {
    return entity.state == 'open' || entity.state == 'opening' ? 'on' : 'off';
  }
  if (entity.domain == 'lock') return entity.state == 'locked' ? 'on' : 'off';
  if (_simpleOnOffDomains.contains(entity.domain)) {
    return entity.state == 'on' ? 'on' : 'off';
  }
  if (entity.domain == 'media_player') {
    if (entity.state == 'playing') return 'on';
    if (entity.state == 'off' || entity.state == 'standby') return 'off';
    return 'neutral';
  }
  return 'neutral';
}

const Map<String, String> _coverStateKeys = <String, String>{
  'open': 'haos.state.open',
  'closed': 'haos.state.closed',
  'opening': 'haos.state.opening',
  'closing': 'haos.state.closing',
};

const Map<String, String> _mediaStateKeys = <String, String>{
  'playing': 'haos.state.playing',
  'paused': 'haos.state.paused',
  'idle': 'haos.state.idle',
  'off': 'haos.state.off',
  'standby': 'haos.state.standby',
  'buffering': 'haos.state.buffering',
  'on': 'haos.state.on',
};

String _localizedMappedState(
  String state,
  Map<String, String> map,
  HaosStrings s,
) {
  final key = map[state];
  return key != null ? s.t(key) : state;
}

/// 实体主状态文本（不可用/未知 → 本地化提示；数值型带单位）。
/// state 为空串表示「缓存占位实体：实时状态尚未刷新」（不缓存旧状态，防误判）。
String formatStateText(HaEntity entity, HaosStrings s) {
  if (entity.state.isEmpty) return s.t('haos.state.pending');
  if (entity.state == 'unavailable') return s.t('haos.state.unavailable');
  if (entity.state == 'unknown') return s.t('haos.state.unknown');
  final attrs = entity.attributes;
  final unit = attrs['unit_of_measurement'] is String
      ? attrs['unit_of_measurement'] as String
      : '';
  switch (entity.domain) {
    case 'sensor':
      return unit.isNotEmpty ? '${entity.state} $unit' : entity.state;
    case 'number':
    case 'input_number':
      return unit.isNotEmpty ? '${entity.state} $unit' : entity.state;
    case 'binary_sensor':
      final dc = attrs['device_class'] is String
          ? attrs['device_class'] as String
          : '';
      if (dc == 'door' ||
          dc == 'window' ||
          dc == 'garage_door' ||
          dc == 'opening') {
        return entity.state == 'on'
            ? s.t('haos.state.open')
            : s.t('haos.state.closed');
      }
      if (dc == 'motion' || dc == 'occupancy' || dc == 'presence') {
        return entity.state == 'on'
            ? s.t('haos.state.detected')
            : s.t('haos.state.clear');
      }
      if (dc == 'moisture') {
        return entity.state == 'on'
            ? s.t('haos.state.wet')
            : s.t('haos.state.dry');
      }
      return entity.state == 'on'
          ? s.t('haos.state.on')
          : s.t('haos.state.off');
    case 'light':
    case 'switch':
    case 'input_boolean':
    case 'fan':
    case 'humidifier':
    case 'siren':
    case 'remote':
    case 'group':
    case 'automation':
    case 'script':
      return entity.state == 'on'
          ? s.t('haos.state.on')
          : s.t('haos.state.off');
    case 'cover':
      return _localizedMappedState(entity.state, _coverStateKeys, s);
    case 'lock':
      if (entity.state == 'locked') return s.t('haos.state.locked');
      if (entity.state == 'unlocked') return s.t('haos.state.unlocked');
      return entity.state;
    case 'media_player':
      return _localizedMappedState(entity.state, _mediaStateKeys, s);
    case 'climate':
      if (attrs['current_temperature'] is num) {
        final value =
            '${attrs['current_temperature']}${unit.isNotEmpty ? ' $unit' : ''}';
        return s.t('haos.control.currentTemp', <String, String>{
          'value': value,
        });
      }
      return entity.state;
    case 'scene':
    case 'button':
    case 'input_button':
      return '—';
    case 'person':
    case 'device_tracker':
      if (entity.state == 'home') return s.t('haos.state.home');
      if (entity.state == 'not_home') return s.t('haos.state.away');
      return entity.state;
    default:
      if (entity.state == 'on') return s.t('haos.state.on');
      if (entity.state == 'off') return s.t('haos.state.off');
      return entity.state;
  }
}

/// 媒体播放器副标题（媒体标题/艺术家，没有则空串）。
String formatMediaTitle(HaEntity entity) {
  final attrs = entity.attributes;
  final title = attrs['media_title'] is String
      ? attrs['media_title'] as String
      : '';
  final artist = attrs['media_artist'] is String
      ? attrs['media_artist'] as String
      : '';
  if (title.isNotEmpty && artist.isNotEmpty) return '$title · $artist';
  if (title.isNotEmpty) return title;
  return artist;
}
