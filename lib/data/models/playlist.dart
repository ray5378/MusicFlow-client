import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/core/l10n/localizations.dart';

/// 歌单模型
class Playlist {
  final String id;
  final String name;
  final String? comment;
  final String? owner;
  final bool public;
  final int songCount;
  final int duration; // 秒
  final DateTime? created;
  final DateTime? changed;
  final String? coverArt;
  final bool isImported; // 来自平台导入/插件同步(非本地自建)
  final String? sourcePlatform; // 来源平台,如 netease / qq / mixed
  final bool favorite; // 当前用户是否收藏该歌单(服务端 /rest/api/v1/playlists 返回)
  final String? pluginLogicalId; // 插件托管副本的逻辑 id(非空即副本)
  final bool isDaily; // 每日推荐类固定歌单(插件副本)
  final bool pluginSynced; // 插件同步歌单(每日刷新/重建)
  final bool isPluginCopyFlag; // 服务端显式副本标记(isPluginCopy/isCopy/pluginManaged)
  final List<Song>? songs; // 歌单详情时才有

  Playlist({
    required this.id,
    required this.name,
    this.comment,
    this.owner,
    this.public = false,
    required this.songCount,
    required this.duration,
    this.created,
    this.changed,
    this.coverArt,
    this.isImported = false,
    this.sourcePlatform,
    this.favorite = false,
    this.pluginLogicalId,
    this.isDaily = false,
    this.pluginSynced = false,
    this.isPluginCopyFlag = false,
    this.songs,
  });

  /// 是否为插件托管的用户级副本（每日/下次刷新会被重建覆盖）。
  ///
  /// 优先认服务端显式字段；旧服务端尚未回传时按逻辑 id 约定兜底识别。
  bool get isPluginCopy =>
      isPluginCopyFlag ||
      (pluginLogicalId?.trim().isNotEmpty ?? false) ||
      isDaily ||
      pluginSynced ||
      _looksLikePluginLogicalId(id);

  static bool _looksLikePluginLogicalId(String id) {
    final normalized = id.trim();
    if (normalized.isEmpty) return false;
    return normalized == 'pl-random-songs' ||
        normalized.startsWith('pl-daily-') ||
        normalized.startsWith('pl-kw-');
  }

  static String? _toPluginLogicalId(Map<String, dynamic> json) {
    final raw = json['pluginLogicalId'] ?? json['plugin_logical_id'];
    if (raw is String && raw.trim().isNotEmpty) return raw.trim();
    return null;
  }

  static bool _readBool(Map<String, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key];
      if (value is bool) return value;
    }
    return false;
  }

  /// 从 JSON 反序列化
  factory Playlist.fromJson(Map<String, dynamic> json) {
    List<Song>? songsList;
    if (json['entry'] != null) {
      songsList = (json['entry'] as List)
          .map((e) => Song.fromJson(e as Map<String, dynamic>))
          .toList();
    }

    return Playlist(
      id: json['id'] as String,
      name: json['name'] as String,
      comment: json['comment'] as String?,
      owner: json['owner'] as String?,
      public: json['public'] as bool? ?? false,
      songCount: (json['songCount'] as num?)?.toInt() ?? 0,
      duration: (json['duration'] as num?)?.toInt() ?? 0,
      created: _parseDate(json['created']),
      changed: _parseDate(json['changed']),
      coverArt: json['coverArt'] as String?,
      isImported: json['isImported'] as bool? ?? false,
      sourcePlatform: json['sourcePlatform'] as String?,
      favorite: json['favorite'] as bool? ?? false,
      pluginLogicalId: _toPluginLogicalId(json),
      isDaily: json['isDaily'] as bool? ?? false,
      pluginSynced: json['pluginSynced'] as bool? ?? false,
      isPluginCopyFlag: _readBool(
        json,
        const <String>['isPluginCopy', 'isCopy', 'pluginManaged'],
      ),
      songs: songsList,
    );
  }

  /// 序列化为 JSON
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'comment': comment,
      'owner': owner,
      'public': public,
      'songCount': songCount,
      'duration': duration,
      'created': created?.toIso8601String(),
      'changed': changed?.toIso8601String(),
      'coverArt': coverArt,
      'isImported': isImported,
      'favorite': favorite,
      if (sourcePlatform != null) 'sourcePlatform': sourcePlatform,
      if (pluginLogicalId != null) 'pluginLogicalId': pluginLogicalId,
      if (isDaily) 'isDaily': isDaily,
      if (pluginSynced) 'pluginSynced': pluginSynced,
      if (isPluginCopyFlag) 'isPluginCopy': isPluginCopyFlag,
      if (songs != null) 'entry': songs!.map((s) => s.toJson()).toList(),
    };
  }

  /// 获取时长字符串(对齐主项目前端:xx时xx分 / xx分)。
  String get durationString {
    final hours = duration ~/ 3600;
    final minutes = (duration % 3600) ~/ 60;
    if (hours > 0 && minutes > 0) {
      return l10nNowCurrent().duration_hours_minutes(hours, minutes);
    }
    if (hours > 0) return l10nNowCurrent().duration_hours(hours);
    return l10nNowCurrent().duration_minutes(minutes);
  }
}

/// 容错日期解析：支持 ISO 8601 字符串、epoch 毫秒/秒数值、以及各种
/// 后端可能返回的格式。解析失败返回 null 而不是抛出 FormatException。
DateTime? _parseDate(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  if (value is num) {
    final ms = value.abs() > 1e12 ? value.toInt() : (value * 1000).toInt();
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }
  final s = value.toString().trim();
  if (s.isEmpty) return null;
  // 标准 ISO 8601。DateTime.parse 本身就接受 "2024-01-01 00:00:00" 空格分隔格式，
  // 此前的 replaceFirst(' ', 'T') 二次兜底不可达（[b41e1 清理] 删除）。
  try {
    return DateTime.parse(s);
  } catch (_) {}
  return null;
}
