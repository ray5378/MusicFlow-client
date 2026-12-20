import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/l10n/localizations.dart';
import 'package:musicflow_client/core/utils/network_error_notifier.dart';
import 'package:musicflow_client/data/models/recommend.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/library/playlist_provider.dart';
import 'package:musicflow_client/providers/offline/offline_cache_daemon.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';
import 'package:musicflow_client/providers/ui/locale_provider.dart';
import 'package:musicflow_client/features/discover/pages/search_page.dart';

/// 首页分区共用的卡片布局与播放辅助（从 `discover_page.dart` 抽出，
/// v5.8.4 大页面拆分子组件，行为零变更）。
///
/// 各分区 widget（最近歌单 / 为你推荐 / 平台推荐 / 类合歌单等）与页面本身
/// 共用这些符号；集中于此避免「页面 ↔ 分区」循环 import。

/// 本地随机分区标题:优先用后端透传的 subtag(如「每日更新」),缺省回落「平台推荐」。
/// 名称去掉末尾「音乐」与主项目前端保持一致。
String localChannelTitle(AppLocalizations loc, LocalRecommendChannel channel) {
  // 关键词漫游频道:标题直接用本地化「关键词」,不拼「·平台推荐」后缀。
  if (channel.source == 'keyword') return loc.discover_keywords;
  final base = channel.name.endsWith(loc.discover_music_suffix)
      ? channel.name.substring(
          0,
          channel.name.length - loc.discover_music_suffix.length,
        )
      : channel.name;
  final tag = (channel.subtag != null && channel.subtag!.isNotEmpty)
      ? channel.subtag!
      : loc.discover_local_random;
  return '$base·$tag';
}

/// 频道归属插件 id:优先用后端透传的 pluginId;旧缓存缺失时按 source/名称兜底推断
/// (类合歌单 → keyword-roam;榜单频道 → `<source>-chart` / `apple-music`;
/// 其余本地随机频道 → `local-random-recommend`)。
String effectiveChannelPluginId(
  LocalRecommendChannel channel, {
  AppLocalizations? loc,
}) {
  if (channel.pluginId.isNotEmpty) return channel.pluginId;
  if (channel.source == 'keyword') return 'keyword-roam';
  final l10n = loc ?? l10nNowCurrent();
  final isChart =
      (channel.subtag ?? '').isNotEmpty ||
      channel.name.endsWith(l10n.discover_chart_suffix);
  if (isChart) {
    return channel.source == 'apple'
        ? 'apple-music'
        : '${channel.source}-chart';
  }
  return 'local-random-recommend';
}

/// 歌单卡片行宽度。
const double kPlaylistCardWidth = 128;

/// 歌单卡片行高度:随文本缩放自适应,避免大字号下溢出。
/// 需容纳:卡片(128 宽方形封面 + 信息区名称/数量) + 悬停上浮与底部阴影净空,
/// 否则 ListView 视口会把浮起后的底部阴影硬切成一条边。
double playlistRailHeight(BuildContext context) {
  final scale = MediaQuery.textScalerOf(context).scale(1);
  return kPlaylistCardWidth + 76 + ((scale - 1) * 44).clamp(0.0, 64.0);
}

/// 打开全屏搜索页。首页标题行搜索按钮与搜索条共用同一入口，
/// 保证各端搜索功能/逻辑一致（所有输入都在搜索页完成）。
void openSearchPage(BuildContext context) {
  Navigator.of(context).push<void>(
    MusicFlowPageRoute<void>(
      context: context,
      builder: (context) => const SearchPage(),
    ),
  );
}

/// 播放本地歌单（供首页歌单卡封面播放按钮与长按菜单使用）。
/// 加载歌单全部歌曲后整单播放，并记录队列来源为歌单（封面叠加跳动竖条）。
///
/// [coverArtId]/[playlistName] 非空时，顺带把该歌单封面（非动态）写入离线缓存，
/// 供首页断网时离线展示。
Future<void> playLocalPlaylistById(
  WidgetRef ref,
  String playlistId, {
  String? coverArtId,
  String? playlistName,
}) async {
  final loc = l10nNow(ref.read(appLanguageProvider).preference);
  final repository = ref.read(playlistRepositoryProvider);
  if (repository == null) {
    NetworkErrorNotifier.show(loc.discover_no_library_selected);
    return;
  }
  try {
    final songs = await repository.getAllPlaylistSongs(playlistId);
    if (songs.isEmpty) {
      NetworkErrorNotifier.show(loc.discover_playlist_empty);
      return;
    }
    // 缓存歌单封面（非动态）供首页离线展示；动态歌单由 cachePlaylistCover 判定跳过。
    final effectiveCover = (coverArtId != null && coverArtId.isNotEmpty)
        ? coverArtId
        : songs.first.coverArt;
    if (effectiveCover != null && effectiveCover.isNotEmpty) {
      unawaited(
        ref
            .read(offlineCacheDaemonProvider)
            .cachePlaylistCover(effectiveCover, playlistName: playlistName),
      );
    }
    await playEffectiveQueue(
      ref,
      songs,
      startIndex: 0,
      shuffleRandomStart: true,
      origin: QueueOrigin(QueueOriginKind.playlist, playlistId),
    );
  } catch (_) {
    NetworkErrorNotifier.show(loc.discover_network_failed_play_playlist);
  }
}

/// 关键词漫游:拉取动态歌单(`pl-kw-*`)全量歌曲 → Fisher–Yates 洗牌 → 整队播放。
///
/// 每次点击都会重新洗牌;队列来源仍标记为歌单(封面「正在播放」指示器与投屏
/// 队列识别照常工作)。投屏/直投场景透传 `playMode: 'shuffle'`(与 Web/HA 对齐)。
/// 成功起播返回 true;仓库未就绪/空歌单/异常返回 false 并已弹提示。
Future<bool> playKeywordRoam(
  WidgetRef ref,
  String playlistId, {
  String? coverArtId,
  String? playlistName,
}) async {
  final loc = l10nNow(ref.read(appLanguageProvider).preference);
  final repository = ref.read(playlistRepositoryProvider);
  if (repository == null) {
    NetworkErrorNotifier.show(loc.discover_no_library_selected);
    return false;
  }
  try {
    final songs = await repository.getAllPlaylistSongs(playlistId);
    if (songs.isEmpty) {
      NetworkErrorNotifier.show(loc.discover_playlist_empty);
      return false;
    }
    final effectiveCover = (coverArtId != null && coverArtId.isNotEmpty)
        ? coverArtId
        : songs.first.coverArt;
    if (effectiveCover != null && effectiveCover.isNotEmpty) {
      unawaited(
        ref
            .read(offlineCacheDaemonProvider)
            .cachePlaylistCover(effectiveCover, playlistName: playlistName),
      );
    }
    final shuffled = List<Song>.of(songs)..shuffle();
    await playEffectiveQueue(
      ref,
      shuffled,
      startIndex: 0,
      origin: QueueOrigin(QueueOriginKind.playlist, playlistId),
      playMode: 'shuffle',
    );
    return true;
  } catch (_) {
    NetworkErrorNotifier.show(loc.discover_network_failed_play_playlist);
    return false;
  }
}
