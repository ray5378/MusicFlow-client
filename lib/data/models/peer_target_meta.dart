/// 播放目标元数据(PlayerTargetMeta)—— 对齐服务端 `/rest/api/v1/peers` 每行的 `meta`。
///
/// 契约见主仓 `docs/renderer-plugin-migration-plan.md` §20.6.1 / §20.9。
/// 客户端**只认**服务端下发的 meta:标签、图标、排序、可遥控、可组队全部来自它,
/// 不再按 `kind` 写协议分支。
///
/// 客户端分发独立、可连接任意版本服务端,因此本文件保留**唯一一张** fallback 表
/// (§20.9.4)。旧服务端没有 `meta` 时按 `kind` 落表;新增协议必须由服务端下发,
/// **禁止**在其它文件再补协议分支 —— `tool/check_target_meta.mjs` 会拦。
library;

/// 目标动作入口(扫描 / 配对 / 设备设置)。
class PlayerTargetActions {
  const PlayerTargetActions({
    this.scan = false,
    this.pair = false,
    this.settings = false,
  });

  final bool scan;
  final bool pair;
  final bool settings;

  factory PlayerTargetActions.fromJson(Map<String, dynamic>? j) =>
      PlayerTargetActions(
        scan: j?['scan'] == true,
        pair: j?['pair'] == true,
        settings: j?['settings'] == true,
      );
}

/// 播放目标元数据。
class PlayerTargetMeta {
  const PlayerTargetMeta({
    required this.protocol,
    required this.labelKey,
    required this.icon,
    required this.order,
    required this.remote,
    required this.canGroup,
    required this.actions,
    required this.capabilities,
  });

  /// 协议标识(local / group / dlna / airplay / sendspin / 第三方协议)。
  final String protocol;

  /// 显示名 i18n key(客户端的本地化文案由 [brandLabel] / 调用方按 key 映射)。
  final String labelKey;

  /// 服务端 MfIcon 图标名(Speaker / Monitor / Airplay / Box …)。
  final String icon;

  /// 排序权重(越小越靠前):本机 0 < 群组 10 < 设备协议。
  final int order;

  /// 能否被遥控。
  final bool remote;

  /// 能否加入组队 / 成员勾选。
  final bool canGroup;

  final PlayerTargetActions actions;

  /// 播放能力位(play / pause / seek / volume / next_previous …)。
  final List<String> capabilities;

  /// 品牌名展示(不做本地化):内置三协议用官方写法,未知协议退大写协议名。
  /// 该映射与 fallback 表同处一文件,是守卫白名单允许的唯一位置。
  String get brandLabel => switch (protocol) {
        'dlna' => 'DLNA',
        'airplay' => 'AirPlay',
        'sendspin' => 'Sendspin',
        _ => protocol.isEmpty ? 'PLAYER' : protocol.toUpperCase(),
      };

  static PlayerTargetMeta? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    final protocol = raw['protocol'];
    final labelKey = raw['labelKey'];
    if (protocol is! String || labelKey is! String) return null;
    final caps = raw['capabilities'];
    return PlayerTargetMeta(
      protocol: protocol,
      labelKey: labelKey,
      icon: (raw['icon'] as String?)?.trim().isNotEmpty == true
          ? raw['icon'] as String
          : 'Speaker',
      order: (raw['order'] as num?)?.toInt() ?? 1000,
      remote: raw['remote'] != false,
      canGroup: raw['canGroup'] == true,
      actions: PlayerTargetActions.fromJson(
        raw['actions'] is Map ? raw['actions'] as Map<String, dynamic> : null,
      ),
      capabilities: caps is List
          ? caps.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
    );
  }

  static PlayerTargetMeta _generic(String protocol) => PlayerTargetMeta(
        protocol: protocol.isEmpty ? 'unknown' : protocol,
        labelKey: 'playerTarget.generic',
        icon: 'Speaker',
        order: 1000,
        remote: true,
        canGroup: false,
        actions: const PlayerTargetActions(),
        capabilities: const <String>[],
      );

  /// 唯一 fallback 表(旧服务端无 meta 时使用)。只允许 5 类内置协议。
  static const Map<String, PlayerTargetMeta> _fallback = <String, PlayerTargetMeta>{
    'local': PlayerTargetMeta(
      protocol: 'local',
      labelKey: 'playerTarget.local',
      icon: 'Speaker',
      order: 0,
      remote: true,
      canGroup: false,
      actions: PlayerTargetActions(),
      capabilities: <String>[],
    ),
    'group': PlayerTargetMeta(
      protocol: 'group',
      labelKey: 'playerTarget.group',
      icon: 'Box',
      order: 10,
      remote: true,
      canGroup: false,
      actions: PlayerTargetActions(settings: true),
      capabilities: <String>[],
    ),
    'dlna': PlayerTargetMeta(
      protocol: 'dlna',
      labelKey: 'playerTarget.dlna',
      icon: 'Monitor',
      order: 20,
      remote: true,
      canGroup: false,
      actions: PlayerTargetActions(scan: true, settings: true),
      capabilities: <String>[],
    ),
    'airplay': PlayerTargetMeta(
      protocol: 'airplay',
      labelKey: 'playerTarget.airplay',
      icon: 'Airplay',
      order: 30,
      remote: true,
      canGroup: true,
      actions: PlayerTargetActions(scan: true, pair: true, settings: true),
      capabilities: <String>[],
    ),
    'sendspin': PlayerTargetMeta(
      protocol: 'sendspin',
      labelKey: 'playerTarget.sendspin',
      icon: 'Speaker',
      order: 40,
      remote: true,
      canGroup: true,
      actions: PlayerTargetActions(scan: true, pair: true, settings: true),
      capabilities: <String>[],
    ),
  };

  /// 旧服务端(kind 无 meta)时的 fallback;未知 kind 落通用 meta,绝不猜协议。
  static PlayerTargetMeta fallbackFor(String kind) =>
      _fallback[kind] ?? _generic(kind);
}

/// 从 `/v1/peers` 行解析元数据:优先服务端 `meta`,缺失时走唯一 fallback 表。
PlayerTargetMeta resolvePeerTargetMeta(Map<String, dynamic> json) =>
    PlayerTargetMeta.tryParse(json['meta']) ??
    PlayerTargetMeta.fallbackFor((json['kind'] ?? '').toString());
