import 'package:flutter/material.dart';
import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/widgets/song_list_item.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';

class DiscoverSongTile extends StatelessWidget {
  const DiscoverSongTile({
    super.key,
    required this.song,
    required this.onPressed,
    required this.onOpenActions,
    this.onLongPress,
    this.isCurrent = false,
  });

  final Song song;
  final VoidCallback onPressed;
  final VoidCallback onOpenActions;
  final VoidCallback? onLongPress;

  /// 该歌曲是否正在播放：封面中央叠加半透明遮罩 + 白色跳动竖条。
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    // MF 歌曲行规格：封面 44 + 行高 64；首页随机歌曲精简到只保留「更多」按钮。
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: MusicFlowSongRow(
        song: song,
        // 外层区块横向 padding 为 0（对齐区块标题），整行宽度铺给高亮底板；
        // 内容通过 contentInset 在底板内部左右内缩 16px：封面与行/底板左缘
        // 留出空白边，悬停/正在播放的底色仍铺满整列，不再紧贴封面。
        contentPadding: EdgeInsets.zero,
        contentInset: EdgeInsets.symmetric(
          horizontal: context.musicFlowSpacing.md,
        ),
        onPressed: onPressed,
        onLongPress: onLongPress ?? onOpenActions,
        onMorePressed: onOpenActions,
        moreSemanticLabel: loc.discover_song_actions_semantics(song.title),
        // 歌名只占一行,过长截断,保证随机歌曲行高与参考稿一致。
        titleMaxLines: 1,
        // 信息区 3 行固定单行（歌名 / 歌手 / 刮削标签），大字号下也不撑破列高。
        metadataMaxLines: 1,
        // 信息区 3 行：歌名 / 歌手 / 刮削标签（音质·码率·格式·大小·时长）。
        richMetadata: true,
        isCurrent: isCurrent,
      ),
    );
  }
}

class DiscoverSongLoading extends StatelessWidget {
  const DiscoverSongLoading({super.key, this.count = 6});

  final int count;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final columns = textScale > 1.3 || constraints.maxWidth < 720 ? 1 : 2;
        final gap = context.musicFlowSpacing.md;
        final itemWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;

        return Wrap(
          spacing: gap,
          runSpacing: context.musicFlowSpacing.xxs,
          children: <Widget>[
            for (var index = 0; index < count; index++)
              SizedBox(
                width: itemWidth,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 72),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: context.musicFlowSpacing.xxs,
                    ),
                    child: Row(
                      children: <Widget>[
                        const MusicFlowSkeleton(width: 48, height: 48),
                        SizedBox(width: context.musicFlowSpacing.sm),
                        const Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              MusicFlowSkeleton.line(height: 16),
                              SizedBox(height: 8),
                              MusicFlowSkeleton.line(width: 112, height: 12),
                            ],
                          ),
                        ),
                        SizedBox(width: context.musicFlowSpacing.sm),
                        const MusicFlowSkeleton(width: 48, height: 48),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
