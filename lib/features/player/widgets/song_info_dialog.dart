import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/utils/song_source_label.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/widgets/windows_title_bar.dart' show isWindowsDesktop;

/// 打开「歌曲信息」弹窗。
///
/// 字段与主项目 Web「歌曲信息」弹窗对齐（标题 / 歌手 / 专辑 / 时长 /
/// 码率·格式 / 年份 / 专辑艺人 / 作曲 / 风格 / 音轨 / 碟号 / 备注 / 歌词 /
/// 文件大小），最后一行是「保存路径 / 来源」：
/// 平台(web)与未入库远程搜索歌曲显示「来源」=「平台中文名（插件名）」，
/// 本地 / WebDAV 显示剥掉 `w:<源id>:` 前缀的真实路径。
///
/// 仅用传入的 [song] 渲染（空值整行不显示）；不调用详情接口。
///
/// 平台样式沿用仓库惯例：桌面端（Windows）用「窗户」样式对话框，其余用底部抽屉。
Future<void> showSongInfoDialog({
  required BuildContext context,
  required Song song,
}) {
  if (isWindowsDesktop) {
    return showMusicFlowDesktopDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (dialogContext) => MusicFlowDesktopDialog(
        icon: AppIcons.info,
        title: AppLocalizations.of(dialogContext).song_info_title,
        child: _SongInfoContent(song: song),
      ),
    );
  }
  return showMusicFlowBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheetContext) => MusicFlowBottomSheet(
      title: AppLocalizations.of(sheetContext).song_info_title,
      constrainToAvailableHeight: true,
      child: SingleChildScrollView(child: _SongInfoContent(song: song)),
    ),
  );
}

/// 歌曲信息正文：一组「标签 — 值」行；值为空的整行不渲染。
class _SongInfoContent extends StatelessWidget {
  const _SongInfoContent({required this.song});

  final Song song;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final isWeb = isPlatformSong(song);
    final isRemote = isRemoteSearchSong(song);
    final isSourceRow = isWeb || isRemote;

    final rows = <Widget?>[
      _InfoRow(label: loc.song_info_field_title, value: song.title),
      _InfoRow(label: loc.song_info_field_artist, value: song.artist),
      _InfoRow(label: loc.song_info_field_album, value: song.album),
      // 时长复用 Song.durationString（与歌曲信息页同一格式化实现）。
      _InfoRow(
        label: loc.song_info_duration,
        value: song.duration == null ? null : song.durationString,
      ),
      _InfoRow(label: loc.song_info_bit_rate, value: _bitRateAndFormat(song)),
      _InfoRow(
        label: loc.song_info_field_year,
        value: (song.year ?? 0) > 0 ? '${song.year}' : null,
      ),
      _InfoRow(label: loc.song_info_field_album_artist, value: song.albumArtist),
      _InfoRow(label: loc.song_info_field_composer, value: song.composer),
      _InfoRow(label: loc.song_info_field_genre, value: song.genre),
      _InfoRow(
        label: loc.song_info_field_track,
        value: (song.track ?? 0) > 0 ? '${song.track}' : null,
      ),
      _InfoRow(
        label: loc.song_info_disc,
        value: (song.discNumber ?? 0) > 0 ? '${song.discNumber}' : null,
      ),
      _InfoRow(label: loc.song_info_field_comment, value: song.comment),
      _InfoRow(
        label: loc.song_info_lyrics,
        value: isRemote
            ? loc.song_info_lyrics_remote
            : (song.hasLyrics == true
                ? loc.song_info_lyrics_present
                : loc.song_info_lyrics_none),
      ),
      _InfoRow(
        label: loc.song_info_file_size,
        value: _fileSize(song.size),
      ),
      // 最后一行：保存路径 / 来源（标签随类型动态变化）。
      _InfoRow(
        label: isSourceRow ? loc.song_info_source : loc.song_info_saved_path,
        value: isRemote
            ? remoteSongSourceValue(song, loc)
            : isWeb
                ? platformSongSourceValue(song, loc)
                : savedPathValue(song),
      ),
    ];

    final visible = rows.whereType<Widget>().toList(growable: false);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: visible,
    );
  }

  /// 码率·格式：`<bitRate> kbps · <SUFFIX>`；只有一侧时有值就只显示那一侧。
  String? _bitRateAndFormat(Song song) {
    final rate = song.bitRate ?? 0;
    final hasRate = rate > 0;
    final suffix = (song.suffix ?? '').trim();
    final format = suffix.isEmpty ? '' : suffix.toUpperCase();
    if (!hasRate && format.isEmpty) return null;
    if (!hasRate) return format;
    return format.isEmpty ? '$rate kbps' : '$rate kbps · $format';
  }

  /// 文件大小格式化：B / KB / MB（≤0 视为未知，整行隐藏）。
  String? _fileSize(int? bytes) {
    if (bytes == null || bytes <= 0) return null;
    if (bytes >= 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(2)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes B';
  }
}

/// 只读的「标签 — 值」信息行（镜像歌曲信息页的行样式）。
class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final resolved = value?.trim() ?? '';
    if (resolved.isEmpty) return const SizedBox.shrink();

    final colors = context.musicFlowColors;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: context.musicFlowSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: context.musicFlowTypography.body.copyWith(
                color: colors.muted,
              ),
            ),
          ),
          SizedBox(width: context.musicFlowSpacing.md),
          Expanded(
            child: Text(
              resolved,
              textAlign: TextAlign.end,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: context.musicFlowTypography.body.copyWith(
                color: colors.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
