// HAOS 数据模型与规范化（对齐 Web 端 frontend/src/views/Haos/types.ts / store.ts）。
// 卡片类型：tile/button/entities/heading/camera 为分区级独立卡片；
// grid 为网格卡片（内部只放 tile/button 子卡片）。所有字段名与后端/Web 保持一致。

class HaosOverride {
  HaosOverride({this.name, this.icon});

  String? name;
  String? icon;

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (name != null) 'name': name,
    if (icon != null) 'icon': icon,
  };

  HaosOverride copy() => HaosOverride(name: name, icon: icon);

  static HaosOverride? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    return HaosOverride(
      name: raw['name'] is String ? raw['name'] as String : null,
      icon: raw['icon'] is String ? raw['icon'] as String : null,
    );
  }
}

class HaosCard {
  HaosCard({required this.id, required this.type});

  String id;
  String type;
  String? title;
  String? icon;
  List<String>? entities;
  Map<String, HaosOverride>? rows;
  // 图标墙显示项（对齐 HA 按钮卡片）
  bool? showName;
  bool? showState;
  bool? showIcon;
  int? iconHeight;
  String? color;
  // grid 卡片列数（1-12）与等宽等高开关
  int? columns;
  bool? square;
  List<HaosCard>? cards;

  bool get isGrid => type == 'grid';
  bool get isCell => type == 'tile' || type == 'button';

  Map<String, dynamic> toJson() {
    final out = <String, dynamic>{'id': id, 'type': type};
    if (type == 'grid') {
      if (columns != null) out['columns'] = columns;
      if (square != null) out['square'] = square;
      out['cards'] = (cards ?? <HaosCard>[]).map((c) => c.toJson()).toList();
      return out;
    }
    if (title != null && title!.isNotEmpty) out['title'] = title;
    if (icon != null && icon!.isNotEmpty) out['icon'] = icon;
    if (entities != null) out['entities'] = List<String>.of(entities!);
    if (rows != null) {
      final r = <String, dynamic>{};
      rows!.forEach((k, v) {
        final j = v.toJson();
        if (j.isNotEmpty) r[k] = j;
      });
      if (r.isNotEmpty) out['rows'] = r;
    }
    if (showName != null) out['showName'] = showName;
    if (showState != null) out['showState'] = showState;
    if (showIcon != null) out['showIcon'] = showIcon;
    if (iconHeight != null) out['iconHeight'] = iconHeight;
    if (color != null) out['color'] = color;
    return out;
  }

  HaosCard copy() => HaosCard.fromJson(toJson())!;

  static HaosCard? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final type = raw['type'];
    if (id is! String || type is! String) return null;
    if (type == 'grid') {
      final children = <HaosCard>[];
      final rawCards = raw['cards'];
      if (rawCards is List) {
        for (final child in rawCards) {
          final nc = fromJson(child);
          if (nc != null && (nc.type == 'tile' || nc.type == 'button')) {
            children.add(nc);
          }
        }
      }
      final c = HaosCard(id: id, type: 'grid')..cards = children;
      final cols = raw['columns'];
      if (cols is int && cols >= 1 && cols <= 12) c.columns = cols;
      if (raw['square'] is bool) c.square = raw['square'] as bool;
      return c;
    }
    final c = HaosCard(id: id, type: type);
    if (raw['title'] is String) c.title = raw['title'] as String;
    if (raw['icon'] is String) c.icon = raw['icon'] as String;
    final ents = raw['entities'];
    if (ents is List) {
      c.entities = ents.whereType<String>().toList();
    }
    final rows = raw['rows'];
    if (rows is Map) {
      final map = <String, HaosOverride>{};
      rows.forEach((k, v) {
        final ov = HaosOverride.fromJson(v);
        if (ov != null) map['$k'] = ov;
      });
      c.rows = map;
    }
    if (raw['showName'] is bool) c.showName = raw['showName'] as bool;
    if (raw['showState'] is bool) c.showState = raw['showState'] as bool;
    if (raw['showIcon'] is bool) c.showIcon = raw['showIcon'] as bool;
    final ih = raw['iconHeight'];
    if (ih is int && ih >= 28 && ih <= 64) c.iconHeight = ih;
    if (raw['color'] is String) c.color = raw['color'] as String;
    return c;
  }
}

class HaosSection {
  HaosSection({required this.id, required this.cards});

  String id;
  List<HaosCard> cards;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'cards': cards.map((c) => c.toJson()).toList(),
  };

  HaosSection copy() =>
      HaosSection(id: id, cards: cards.map((c) => c.copy()).toList());

  static HaosSection? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String) return null;
    final cards = <HaosCard>[];
    final rawCards = raw['cards'];
    if (rawCards is List) {
      for (final c in rawCards) {
        final nc = HaosCard.fromJson(c);
        if (nc != null) cards.add(nc);
      }
    }
    return HaosSection(id: id, cards: cards);
  }
}

class HaosView {
  HaosView({
    required this.id,
    required this.title,
    required this.sections,
    this.columns,
  });

  String id;
  String title;
  List<HaosSection> sections;

  /// 分区内独立卡片网格列数（1-12）；null 表示自动（320px 最小列宽公式）。
  int? columns;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'sections': sections.map((s) => s.toJson()).toList(),
    if (columns != null) 'columns': columns,
  };

  HaosView copy() => HaosView(
    id: id,
    title: title,
    columns: columns,
    sections: sections.map((s) => s.copy()).toList(),
  );

  static HaosView? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String) return null;
    final sections = <HaosSection>[];
    final rawSections = raw['sections'];
    if (rawSections is List) {
      for (final s in rawSections) {
        final ns = HaosSection.fromJson(s);
        if (ns != null) sections.add(ns);
      }
    }
    final cols = raw['columns'];
    return HaosView(
      id: id,
      title: raw['title'] is String ? raw['title'] as String : '',
      sections: sections,
      columns: cols == null
          ? null
          : (cols is int && cols >= 1 && cols <= 12 ? cols : null),
    );
  }
}

class HaosDashboard {
  HaosDashboard({
    List<HaosView>? views,
    Map<String, HaosOverride>? entityOverrides,
  }) : views = views ?? <HaosView>[],
       entityOverrides = entityOverrides ?? <String, HaosOverride>{};

  List<HaosView> views;
  Map<String, HaosOverride> entityOverrides;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'views': views.map((v) => v.toJson()).toList(),
    'entityOverrides': <String, dynamic>{
      for (final e in entityOverrides.entries)
        if (e.value.toJson().isNotEmpty) e.key: e.value.toJson(),
    },
  };

  HaosDashboard copy() => HaosDashboard(
    views: views.map((v) => v.copy()).toList(),
    entityOverrides: <String, HaosOverride>{
      for (final e in entityOverrides.entries) e.key: e.value.copy(),
    },
  );

  /// 规范化后端返回的仪表板（与 Web store.normalizeDashboard 一致）。
  static HaosDashboard fromJson(dynamic raw) {
    final out = HaosDashboard();
    final views = raw is Map ? raw['views'] : null;
    if (views is List) {
      for (final v in views) {
        final nv = HaosView.fromJson(v);
        if (nv != null) out.views.add(nv);
      }
    }
    final overrides = raw is Map ? raw['entityOverrides'] : null;
    if (overrides is Map) {
      overrides.forEach((k, v) {
        final ov = HaosOverride.fromJson(v);
        if (ov != null) out.entityOverrides['$k'] = ov;
      });
    }
    return out;
  }
}

class HaEntity {
  HaEntity({
    required this.entityId,
    required this.domain,
    required this.state,
    required this.attributes,
    required this.lastChanged,
    required this.lastUpdated,
    required this.name,
    this.areaId,
    this.areaName,
    this.hidden = false,
    this.disabled = false,
  });

  final String entityId;
  final String domain;
  final String state;
  final Map<String, dynamic> attributes;
  final String lastChanged;
  final String lastUpdated;
  final String name;
  final String? areaId;
  final String? areaName;
  final bool hidden;
  final bool disabled;

  HaEntity withState({
    required String state,
    Map<String, dynamic>? attributes,
    String? lastChanged,
    String? lastUpdated,
  }) {
    return HaEntity(
      entityId: entityId,
      domain: domain,
      state: state,
      attributes: attributes ?? this.attributes,
      lastChanged: lastChanged ?? this.lastChanged,
      lastUpdated: lastUpdated ?? this.lastUpdated,
      name: name,
      areaId: areaId,
      areaName: areaName,
      hidden: hidden,
      disabled: disabled,
    );
  }

  static HaEntity? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['entity_id'];
    if (id is! String) return null;
    final domain = raw['domain'] is String
        ? raw['domain'] as String
        : (id.contains('.') ? id.substring(0, id.indexOf('.')) : '');
    return HaEntity(
      entityId: id,
      domain: domain,
      state: raw['state'] is String ? raw['state'] as String : '',
      attributes: raw['attributes'] is Map
          ? Map<String, dynamic>.from(raw['attributes'] as Map)
          : <String, dynamic>{},
      lastChanged: raw['last_changed'] is String
          ? raw['last_changed'] as String
          : '',
      lastUpdated: raw['last_updated'] is String
          ? raw['last_updated'] as String
          : '',
      name: raw['name'] is String ? raw['name'] as String : '',
      areaId: raw['area_id'] is String ? raw['area_id'] as String : null,
      areaName: raw['area_name'] is String ? raw['area_name'] as String : null,
      hidden: raw['hidden'] == true,
      disabled: raw['disabled'] == true,
    );
  }
}

class HaArea {
  HaArea({required this.areaId, required this.name});

  final String areaId;
  final String name;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'area_id': areaId,
    'name': name,
  };

  static HaArea? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['area_id'];
    if (id is! String) return null;
    return HaArea(
      areaId: id,
      name: raw['name'] is String ? raw['name'] as String : id,
    );
  }
}

class HaosStatus {
  HaosStatus({
    this.configured = false,
    this.connected = false,
    this.state = 'unconfigured',
    this.haVersion = '',
    this.lastError,
    this.lastSyncAt,
    this.reconnectAttempt = 0,
    this.entityCount = 0,
    this.areaCount = 0,
    List<String>? toggleDomains,
  }) : toggleDomains = toggleDomains ?? <String>[];

  final bool configured;
  final bool connected;
  final String state;
  final String haVersion;
  final String? lastError;
  final String? lastSyncAt;
  final int reconnectAttempt;
  final int entityCount;
  final int areaCount;
  final List<String> toggleDomains;

  static HaosStatus fromJson(dynamic raw) {
    if (raw is! Map) return HaosStatus();
    final configured = raw['configured'] == true;
    final connected = raw['connected'] == true;
    final st = raw['state'];
    return HaosStatus(
      configured: configured,
      connected: connected,
      state: st is String && st.isNotEmpty
          ? st
          : (connected
                ? 'connected'
                : (configured ? 'connecting' : 'unconfigured')),
      haVersion: raw['haVersion'] is String ? raw['haVersion'] as String : '',
      lastError: raw['lastError'] is String ? raw['lastError'] as String : null,
      lastSyncAt: raw['lastSyncAt'] is String
          ? raw['lastSyncAt'] as String
          : null,
      reconnectAttempt: _toInt(raw['reconnectAttempt']),
      entityCount: _toInt(raw['entityCount']),
      areaCount: _toInt(raw['areaCount']),
      toggleDomains: raw['toggleDomains'] is List
          ? (raw['toggleDomains'] as List).whereType<String>().toList()
          : <String>[],
    );
  }

  /// 应用 WS/接口推送的状态补丁（缺省字段沿用旧值，与 Web applyStatus 对齐）。
  HaosStatus merge(dynamic raw) {
    if (raw is! Map) return this;
    final configured = raw.containsKey('configured')
        ? raw['configured'] == true
        : this.configured;
    final connected = raw.containsKey('connected')
        ? raw['connected'] == true
        : this.connected;
    final st = raw['state'];
    return HaosStatus(
      configured: configured,
      connected: connected,
      state: st is String && st.isNotEmpty
          ? st
          : (raw.containsKey('connected') || raw.containsKey('configured')
                ? (connected
                      ? 'connected'
                      : (configured ? 'connecting' : 'unconfigured'))
                : this.state),
      haVersion: raw['haVersion'] is String
          ? raw['haVersion'] as String
          : this.haVersion,
      lastError: raw.containsKey('lastError')
          ? (raw['lastError'] is String ? raw['lastError'] as String : null)
          : this.lastError,
      lastSyncAt: raw['lastSyncAt'] is String
          ? raw['lastSyncAt'] as String
          : this.lastSyncAt,
      reconnectAttempt: raw.containsKey('reconnectAttempt')
          ? _toInt(raw['reconnectAttempt'])
          : this.reconnectAttempt,
      entityCount: raw.containsKey('entityCount')
          ? _toInt(raw['entityCount'])
          : this.entityCount,
      areaCount: raw.containsKey('areaCount')
          ? _toInt(raw['areaCount'])
          : this.areaCount,
      toggleDomains: raw['toggleDomains'] is List
          ? (raw['toggleDomains'] as List).whereType<String>().toList()
          : this.toggleDomains,
    );
  }

  HaosStatus copyWith({String? haVersion, String? lastSyncAt}) {
    return HaosStatus(
      configured: configured,
      connected: connected,
      state: state,
      haVersion: haVersion ?? this.haVersion,
      lastError: lastError,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      reconnectAttempt: reconnectAttempt,
      entityCount: entityCount,
      areaCount: areaCount,
      toggleDomains: toggleDomains,
    );
  }
}

int _toInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

class HaosDashboardResponse {
  HaosDashboardResponse({required this.version, required this.dashboard});

  final int version;
  final HaosDashboard dashboard;
}
