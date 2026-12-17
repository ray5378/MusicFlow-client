import 'package:flutter/widgets.dart';

import 'package:musicflow_client/core/theme/app_icons.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';

/// 「播放全部」按钮的三态（播放 / 暂停 / 继续）解析结果。
typedef PlayAllToggle = ({
  String label,
  IconData icon,
  VoidCallback? onPressed,
});

/// 多首音乐集合（歌单/专辑/艺术家等）的「播放全部」按钮状态：
/// - 该集合未在播放：[onPlay] 原样播放全部；
/// - 该集合正在播放：变为常亮的暂停/继续按钮，点击暂停或继续当前播放。
PlayAllToggle resolvePlayAllToggle({
  required AppLocalizations loc,
  required bool isNowPlaying,
  required bool isPlaying,
  required VoidCallback? onPlay,
  required VoidCallback onTogglePlayback,
  String? idleLabel,
  IconData idleIcon = AppIcons.play,
}) {
  if (isNowPlaying && onPlay != null) {
    return (
      label: isPlaying ? loc.player_pause : loc.widgets_play,
      icon: isPlaying ? AppIcons.pause : AppIcons.play,
      onPressed: onTogglePlayback,
    );
  }
  return (
    label: idleLabel ?? loc.library_play_all,
    icon: idleIcon,
    onPressed: onPlay,
  );
}
