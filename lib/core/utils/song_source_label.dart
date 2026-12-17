import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';

/// 歌曲「保存路径 / 来源」展示工具（歌曲信息弹窗等共用）。
///
/// - 平台(web)歌曲：`来源` = 「平台中文名（插件名）」，如「网易云（go-music-dl）」；
/// - 本地 / WebDAV 歌曲：`保存路径` = 剥掉 `w:<源id>:` 前缀后的真实路径/href。
///
/// 全部为纯函数、无副作用；文案一律走传入的 [AppLocalizations]，
/// 便于复用与单元测试（util 层拿不到 vue-i18n 那样的全局 t，故显式传入）。

/// 来源平台 slug → 本地化平台名。
///
/// 内置平台返回其本地化名；未知 slug 回退原名（仍可辨认来源）；空串回退空串。
String platformDisplayName(String? slug, AppLocalizations loc) {
  final raw = slug?.trim() ?? '';
  switch (raw.toLowerCase()) {
    case 'netease':
      return loc.platform_netease;
    case 'qq':
      return loc.platform_qq;
    case 'kugou':
      return loc.platform_kugou;
    case 'kuwo':
      return loc.platform_kuwo;
    case 'migu':
      return loc.platform_migu;
    case 'qianqian':
      return loc.platform_qianqian;
    case 'soda':
      return loc.platform_soda;
    case 'huawei':
      return loc.platform_huawei;
    case 'apple':
      return loc.platform_apple;
    default:
      return raw;
  }
}

/// 源内路径前缀：本地 `l:<sourceId>:<绝对路径>`、WebDAV `w:<sourceId>:<href>`、
/// SMB `s:<sourceId>:<共享内路径>`；UI 层剥掉内部前缀只显示音乐源里的真实路径。
///
/// 注意：[Song.path] 字段本身语义不改，剥前缀**仅在展示层**做。
/// 无前缀 / 不匹配的路径原样返回。
String stripSourcePrefix(String path) {
  final match = RegExp(
    r'^(?:l|w|s):[^:]*(?::(.*))?$',
    dotAll: true,
  ).firstMatch(path);
  if (match == null) return path;
  return match.group(1) ?? '';
}

/// 兼容旧调用名；语义等同 [stripSourcePrefix]。
String stripWebdavPrefix(String path) => stripSourcePrefix(path);

/// 是否为平台(web)歌曲：与主项目判定一致（[Song.isWeb] 或 [Song.rowType] == 'web'）。
bool isPlatformSong(Song song) => song.isWeb == true || song.rowType == 'web';

/// 是否为「未入库的远程搜索结果」：id 形如 `remote:<plugin>:<platform>:<id>`，
/// 或试听流指向 `/rest/stream-remote`。这类行没有库内 path/歌词，来源按平台展示。
bool isRemoteSearchSong(Song song) {
  if (song.id.startsWith('remote:')) return true;
  final url = song.previewStreamUrl ?? '';
  return song.isPreview && url.contains('/rest/stream-remote');
}

/// 「来源」行的值（未入库远程行）：与平台歌同样展示「平台中文名（插件名）」。
/// 来源缺失时回退解析 id 前缀 `remote:<plugin>:<platform>:` 与 [Song.previewSource]。
String remoteSongSourceValue(Song song, AppLocalizations loc) {
  var platform = (song.sourcePlatform ?? '').trim();
  var plugin = (song.sourcePluginId ?? '').trim();
  final match = RegExp(r'^remote:([^:]*):([^:]*):').firstMatch(song.id);
  if (match != null) {
    if (plugin.isEmpty) plugin = match.group(1) ?? '';
    if (platform.isEmpty) platform = match.group(2) ?? '';
  }
  if (platform.isEmpty) platform = (song.previewSource ?? '').trim();
  final name = platformDisplayName(platform, loc);
  if (name.isNotEmpty && plugin.isNotEmpty) return '$name（$plugin）';
  return plugin.isNotEmpty ? plugin : name;
}

/// 「来源」行的值（平台歌）：「平台中文名（插件名）」。
/// 只有一侧有值时只显示那一侧；两侧都空返回空串（调用方据此隐藏整行）。
String platformSongSourceValue(Song song, AppLocalizations loc) {
  final platform = platformDisplayName(song.sourcePlatform, loc);
  final plugin = (song.sourcePluginId ?? '').trim();
  if (platform.isNotEmpty && plugin.isNotEmpty) return '$platform（$plugin）';
  return plugin.isNotEmpty ? plugin : platform;
}

/// 「保存路径」行的值（本地 / WebDAV / SMB）：剥掉 `l:/w:/s:<源id>:` 前缀的真实路径。
String savedPathValue(Song song) => stripSourcePrefix((song.path ?? '').trim());
