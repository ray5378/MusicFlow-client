// HAOS 本地配置缓存：缓存仪表板配置（视图/分区/卡片/自定义命名/图标覆盖）与
// 实体静态元数据（名称/域/区域/设备类等仅用于首屏展示的字段）。
//
// 明确**不缓存实体实时状态**（state 与可变的 attributes）：缓存首屏里实体状态
// 一律为空（视为「状态未刷新」），UI 显示占位并禁用实体控制，避免用旧状态
// 误判而误点开关。实时状态只来自服务端 WS 快照/状态接口。
//
// 存储用 JsonFileStore（每键独立文件、tmp+rename 原子写），不写 SharedPreferences
// （Windows prefs 每次写任意键都全量重写整个文件，haos 缓存可达数百 KB）。
import 'dart:convert';

import 'package:musicflow_client/data/sources/json_file_store.dart';

import '../models/haos_models.dart';

/// 缓存结构版本；结构不兼容升级时 +1，旧缓存直接丢弃。
const int haosCacheSchema = 1;

/// 缓存文件键（单键：切换账号/媒体库/登出时整份清理，不做多份残留）。
const String haosCacheKey = 'haos_cache_v1';

/// 实体静态元数据允许缓存的 attributes 白名单（仅展示用：图标/状态文案单位），
/// 不含 brightness/color_temp_kelvin/volume_level/current_position 等实时值。
const List<String> haosMetaAttrWhitelist = <String>[
  'device_class',
  'icon',
  'unit_of_measurement',
];

class HaosEntityMeta {
  HaosEntityMeta({
    required this.entityId,
    required this.domain,
    required this.name,
    this.areaId,
    this.areaName,
    this.hidden = false,
    this.disabled = false,
    this.attributes = const <String, dynamic>{},
  });

  final String entityId;
  final String domain;
  final String name;
  final String? areaId;
  final String? areaName;
  final bool hidden;
  final bool disabled;
  final Map<String, dynamic> attributes;

  /// 从实时实体抽取「可缓存」的静态字段（忽略 state/lastChanged 等实时值）。
  factory HaosEntityMeta.fromEntity(HaEntity e) {
    final attrs = <String, dynamic>{};
    for (final k in haosMetaAttrWhitelist) {
      final v = e.attributes[k];
      if (v is String || v is num || v is bool) attrs[k] = v;
    }
    return HaosEntityMeta(
      entityId: e.entityId,
      domain: e.domain,
      name: e.name,
      areaId: e.areaId,
      areaName: e.areaName,
      hidden: e.hidden,
      disabled: e.disabled,
      attributes: attrs,
    );
  }

  /// 缓存占位实体：state 置空串，UI 据此判定「状态未刷新」（显示占位、禁用控制）。
  HaEntity toPlaceholderEntity() => HaEntity(
    entityId: entityId,
    domain: domain,
    state: '',
    attributes: Map<String, dynamic>.unmodifiable(attributes),
    lastChanged: '',
    lastUpdated: '',
    name: name,
    areaId: areaId,
    areaName: areaName,
    hidden: hidden,
    disabled: disabled,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'entityId': entityId,
    'domain': domain,
    'name': name,
    if (areaId != null) 'areaId': areaId,
    if (areaName != null) 'areaName': areaName,
    if (hidden) 'hidden': true,
    if (disabled) 'disabled': true,
    if (attributes.isNotEmpty) 'attributes': attributes,
  };

  static HaosEntityMeta? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['entityId'];
    if (id is! String || id.isEmpty) return null;
    final attrs = <String, dynamic>{};
    final rawAttrs = raw['attributes'];
    if (rawAttrs is Map) {
      for (final k in haosMetaAttrWhitelist) {
        final v = rawAttrs[k];
        if (v is String || v is num || v is bool) attrs[k] = v;
      }
    }
    return HaosEntityMeta(
      entityId: id,
      domain: raw['domain'] is String ? raw['domain'] as String : '',
      name: raw['name'] is String ? raw['name'] as String : '',
      areaId: raw['areaId'] is String ? raw['areaId'] as String : null,
      areaName: raw['areaName'] is String ? raw['areaName'] as String : null,
      hidden: raw['hidden'] == true,
      disabled: raw['disabled'] == true,
      attributes: attrs,
    );
  }
}

/// 磁盘缓存内容：仪表板配置 + 实体静态元数据（不含实体实时状态）。
class HaosCacheData {
  HaosCacheData({
    required this.server,
    required this.libraryId,
    required this.version,
    required this.dashboard,
    required this.areas,
    required this.entities,
    this.savedAt = 0,
    this.schema = haosCacheSchema,
  });

  /// 规范化后的服务端基地址（缓存归属校验用）。
  final String server;

  /// 媒体库（账号）ID（缓存归属校验用）。
  final String libraryId;

  /// 缓存时仪表板版本号（下次保存的乐观锁基准；后台刷新会更新）。
  final int version;
  final HaosDashboard dashboard;
  final List<HaArea> areas;
  final List<HaosEntityMeta> entities;
  final int savedAt;
  final int schema;

  String encode() => jsonEncode(<String, dynamic>{
    'schema': schema,
    'server': server,
    'libraryId': libraryId,
    'version': version,
    'savedAt': savedAt,
    'dashboard': dashboard.toJson(),
    'areas': areas.map((a) => a.toJson()).toList(),
    'entities': entities.map((e) => e.toJson()).toList(),
  });

  /// 解析缓存文本；损坏/版本不兼容返回 null（调用方回退到在线拉取）。
  static HaosCacheData? decode(String raw) {
    try {
      final doc = jsonDecode(raw);
      if (doc is! Map) return null;
      if (doc['schema'] != haosCacheSchema) return null;
      final server = doc['server'];
      final libraryId = doc['libraryId'];
      if (server is! String || server.isEmpty) return null;
      if (libraryId is! String || libraryId.isEmpty) return null;
      final areas = <HaArea>[];
      if (doc['areas'] is List) {
        for (final a in doc['areas'] as List) {
          final area = HaArea.fromJson(a);
          if (area != null) areas.add(area);
        }
      }
      final entities = <HaosEntityMeta>[];
      if (doc['entities'] is List) {
        for (final e in doc['entities'] as List) {
          final meta = HaosEntityMeta.fromJson(e);
          if (meta != null) entities.add(meta);
        }
      }
      return HaosCacheData(
        server: server,
        libraryId: libraryId,
        version: doc['version'] is num ? (doc['version'] as num).toInt() : 0,
        dashboard: HaosDashboard.fromJson(doc['dashboard']),
        areas: areas,
        entities: entities,
        savedAt: doc['savedAt'] is num ? (doc['savedAt'] as num).toInt() : 0,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 缓存读写（JsonFileStore 独立文件原子写；失败只记日志不抛出）。
class HaosCacheStore {
  static Future<HaosCacheData?> read() async {
    final raw = await JsonFileStore.instance.readString(haosCacheKey);
    if (raw == null || raw.isEmpty) return null;
    return HaosCacheData.decode(raw);
  }

  static Future<void> write(HaosCacheData data) async {
    await JsonFileStore.instance.writeString(haosCacheKey, data.encode());
  }

  static Future<void> clear() async {
    await JsonFileStore.instance.remove(haosCacheKey);
  }
}
