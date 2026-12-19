import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/utils/song_quality.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/providers/ui/app_visibility_provider.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/widgets/music_flow_artwork.dart';
import 'package:musicflow_client/widgets/music_flow_metadata_line.dart';

enum MusicFlowSongRowVariant { albumTrack, standard, topRank }

/// MF `SongTable.vue` 歌曲行规格：行高 64、圆角 8、封面 44（圆角 6 + 底部柔和
/// 投影）、桌面列宽（序号 56 / 歌手 180 / 专辑 200 / 时长 80）。
/// 歌曲行标准行高（行内 title/metadata 单行、标准字号下恒定）。
/// 公开给固定行高列表（WindowedListView.itemExtent 等）复用（PF-8）。
const double kMusicFlowSongRowHeight = 64;

const double _kSongRowHeight = kMusicFlowSongRowHeight;
const double _kSongRowRadius = 8;
const double _kSongRowIndexWidth = 56;
const double _kSongRowArtistWidth = 180;
const double _kSongRowAlbumWidth = 200;
const double _kSongRowDurationWidth = 80;
const double _kSongRowCoverSize = 44;
const double _kSongRowCoverRadius = 6;
const double _kSongRowTitleGap = 14;

const BorderRadius _kSongRowBorderRadius = BorderRadius.all(
  Radius.circular(_kSongRowRadius),
);

/// 正在播放强调色（MF `--fnos-yellow`）：暗色 #f8bf28，浅色 #b7791f。
Color musicFlowSongPlayingColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFF8BF28)
    : const Color(0xFFB7791F);

/// 歌曲行整行悬停底色：中性 raised 底 + 8% 主题强调色，
/// 由 [MusicFlowHoverFloat] 统一铺满整行（含右侧更多按钮），
/// 不再依赖行内主按钮的 InkWell 悬停叠色（那只覆盖左侧内容区，会让按钮区掉色）。
const double _kSongRowHoverAccentAlpha = 0.08;

/// 更多按钮二次高亮：在整行悬停底色上再叠一层强调色（共 16%），
/// 形成同色系更深一档的彩色高亮，而不是把按钮区漂白成无色的表层色块。
const double _kSongRowMoreHoverAccentAlpha = 0.16;

Color musicFlowSongRowHoverFill(BuildContext context) {
  final colors = context.musicFlowColors;
  return Color.alphaBlend(
    colors.accent.withValues(alpha: _kSongRowHoverAccentAlpha),
    colors.raised,
  );
}

Color musicFlowSongRowMoreHoverFill(BuildContext context) {
  final colors = context.musicFlowColors;
  return Color.alphaBlend(
    colors.accent.withValues(alpha: _kSongRowMoreHoverAccentAlpha),
    colors.raised,
  );
}

/// A media-first song row styled after MusicFlow Web's `SongTable` row:
/// - 整行悬停：上浮 5px + 底部立体阴影 + 底色高亮；封面淡入播放遮罩、序号换播放图标。
/// - 正在播放：黄色渐变底 + 黄色加粗标题 + 左侧跳动条；鼠标悬停同样上浮并
///   出现底部外阴影，但黄色高亮底色与封面保持原样（不叠加悬停底色/播放遮罩），
///   也不让阴影透过半透明渐变底把行压暗。
/// - 列随窗口宽度自适应：宽屏显示序号/歌手/专辑/时长列，窄屏收敛为紧凑两行信息。
class MusicFlowSongRow extends StatelessWidget {
  const MusicFlowSongRow({
    super.key,
    required this.song,
    this.index = 0,
    this.variant = MusicFlowSongRowVariant.standard,
    this.rank,
    this.coverArtId,
    this.contentPadding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 2,
    ),
    this.contentInset = EdgeInsets.zero,
    this.onPressed,
    this.onLongPress,
    this.onMorePressed,
    this.moreSemanticLabel,
    this.selectionMode = false,
    this.selected = false,
    this.onToggleSelected,
    this.isCurrent = false,
    this.isFavorite,
    this.isPreview,
    this.showMoreButton = true,
    this.titleMaxLines = 1,
    this.metadataMaxLines = 2,
    this.coverSize = _kSongRowCoverSize,
    this.richMetadata = false,
    this.deferCover = false,
  });

  final Song song;
  final int index;
  final MusicFlowSongRowVariant variant;
  final int? rank;
  final String? coverArtId;
  final EdgeInsetsGeometry contentPadding;

  /// 悬停底色铺满整行（含 [contentPadding] 区域）时的行内内容缩进：
  /// 与 [contentPadding] 不同，它放在 [MusicFlowHoverFloat] 内部，因此
  /// 悬停/正在播放的高亮底板仍横跨整行宽度，封面与文字再相对底板内缩，
  /// 避免封面紧贴高亮底板左缘（首页随机歌曲等无外层留白的独立歌曲列）。
  final EdgeInsetsGeometry contentInset;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final VoidCallback? onMorePressed;
  final String? moreSemanticLabel;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onToggleSelected;
  final bool isCurrent;
  final bool? isFavorite;
  final bool? isPreview;
  final bool showMoreButton;

  /// 歌名最大行数。默认 1 行（对齐 MF 单行省略）；大字号无障碍时自动放宽。
  final int titleMaxLines;

  /// 底部信息行(歌手 · 时长)最大行数。默认 2；队列等固定行高列表传 1。
  final int metadataMaxLines;

  /// 延迟加载封面：置 true 时不构建封面图，仅渲染同尺寸占位。
  final bool deferCover;

  /// 封面尺寸。默认 44（对齐 MF 歌曲行）。
  final double coverSize;

  /// 底部信息行是否为「歌手 / 音质标签」丰富格式（首页随机歌曲使用）。
  final bool richMetadata;

  bool get _favorite => isFavorite ?? song.starred;
  bool get _preview => isPreview ?? song.isPreview;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final artist = song.artist?.trim();
    final artistText = artist != null && artist.isNotEmpty ? artist : '-';
    final rawAlbum = song.album?.trim();
    final albumText = rawAlbum != null && rawAlbum.isNotEmpty ? rawAlbum : '—';
    final selectionAction = onToggleSelected ?? onPressed;
    final mainAction = selectionMode ? selectionAction : onPressed;
    final mainLongPress = selectionMode ? selectionAction : onLongPress;
    final moreAction = selectionMode || !showMoreButton
        ? null
        : onMorePressed ?? onLongPress;
    final semanticLabel = selectionMode
        ? <String>[
            song.title,
            artistText,
            song.durationString,
            if (selected) loc.widgets_song_selected,
          ].join('，')
        : _buildSemanticLabel(artistText, loc);
    final hasMainAction = mainAction != null || mainLongPress != null;
    final bool highlightCurrent = isCurrent && !selectionMode;
    final playingColor = musicFlowSongPlayingColor(context);

    return Padding(
      padding: contentPadding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : 960.0;
          final textScale = MediaQuery.textScalerOf(context).scale(1);
          // 固定行高列表(队列/随机歌曲)在调用方显式限制为单行,不随大字号放开。
          final fixedSingleLine = titleMaxLines == 1 && metadataMaxLines == 1;
          final relaxTitle = textScale > 1.3 && !fixedSingleLine;
          final relaxMetadata = textScale > 1.3 && !fixedSingleLine;
          // 窗口自适应列：宽屏按 MF 桌面表格显示，窄屏逐级收起。
          final showIndex =
              variant != MusicFlowSongRowVariant.standard || width >= 560;
          // 窗口自适应列：宽屏按 MF 桌面表格显示；不足时收进标题副行。
          final showArtistColumn = width >= 900;
          final showAlbumColumn = width >= 1200;
          // 歌手/时长列成组出现，窄屏统一收进「歌手 · 时长」副行。
          final showDurationColumn = showArtistColumn;

          // PF-7：行级 RepaintBoundary —— 整个 HoverFloat（含悬停填充/阴影
          // 与跳动条动画）圈在行内重绘，不连带列表其它行与外层滚动区域。
          return RepaintBoundary(
            child: MusicFlowHoverFloat(
              borderRadius: _kSongRowBorderRadius,
              // 正在播放：MF 黄色左右渐变底；悬停只上浮 + 底部外侧阴影，
              // 不换底色（hoverColor 为 null，悬停沿用 baseGradient），
              // 阴影只画在圆角卡片外侧避免透底压暗，封面也不叠加播放遮罩
              // （见 builder 内的 coverHovered）。
              baseGradient: highlightCurrent
                  ? LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: <Color>[
                        playingColor.withValues(alpha: 0.18),
                        playingColor.withValues(alpha: 0.03),
                      ],
                    )
                  : null,
              hoverColor: highlightCurrent
                  ? null
                  : musicFlowSongRowHoverFill(context),
              shadowOutsideOnly: highlightCurrent,
              // 歌曲行不加卡片扫光；悬停阴影走默认底部立体阴影。
              sheen: false,
              builder: (context, hovered) {
                final mainContent = Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    if (showIndex)
                      _buildIndexLeading(context, hovered: hovered),
                    Expanded(
                      child: _buildTitleColumn(
                        context,
                        // 正在播放行悬停时封面保持不动，不叠加播放遮罩。
                        hovered: hovered && !highlightCurrent,
                        artistText: artistText,
                        showArtistColumn: showArtistColumn,
                        relaxTitle: relaxTitle,
                        relaxMetadata: relaxMetadata,
                      ),
                    ),
                    if (showArtistColumn)
                      _buildTextColumn(
                        context,
                        _kSongRowArtistWidth,
                        artistText,
                      ),
                    if (showAlbumColumn)
                      _buildTextColumn(context, _kSongRowAlbumWidth, albumText),
                    if (showDurationColumn)
                      _buildTextColumn(
                        context,
                        _kSongRowDurationWidth,
                        song.durationString,
                        center: true,
                      ),
                  ],
                );
                final main = hasMainAction
                    ? MusicFlowPressable(
                        semanticLabel: semanticLabel,
                        pressedOverlayColor: Colors.transparent,
                        selected: selectionMode
                            ? selected
                            : (isCurrent ? true : null),
                        onPressed: mainAction,
                        onLongPress: mainLongPress,
                        // 桌面右键 = 长按菜单（打开歌曲操作面板）。
                        onSecondaryTap: mainLongPress,
                        // 整行悬停底色由外层 HoverFloat 统一铺满（含更多按钮），
                        // 这里关掉只覆盖左侧内容区的 InkWell 强调色叠层，避免行内两截颜色。
                        hoverOverlayColor: Colors.transparent,
                        minimumSize: const Size(0, _kSongRowHeight),
                        borderRadius: _kSongRowBorderRadius,
                        child: mainContent,
                      )
                    : Semantics(
                        container: true,
                        selected: selectionMode
                            ? selected
                            : (isCurrent ? true : null),
                        label: semanticLabel,
                        child: ExcludeSemantics(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minHeight: _kSongRowHeight,
                            ),
                            child: mainContent,
                          ),
                        ),
                      );

                final rowContent = Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(child: main),
                    if (selectionMode && selectionAction != null) ...<Widget>[
                      SizedBox(width: context.musicFlowSpacing.xs),
                      MusicFlowIconButton(
                        icon: selected ? AppIcons.checkCircle : AppIcons.radio,
                        label: selected
                            ? loc.widgets_song_deselect(song.title)
                            : loc.widgets_song_select(song.title),
                        selected: selected,
                        onPressed: selectionAction,
                      ),
                    ] else if (moreAction != null) ...<Widget>[
                      SizedBox(width: context.musicFlowSpacing.xs),
                      _SongRowMoreButton(
                        label:
                            moreSemanticLabel ??
                            loc.widgets_song_more_semantics(song.title),
                        onPressed: moreAction,
                      ),
                    ],
                  ],
                );
                return ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: _kSongRowHeight),
                  child: Padding(padding: contentInset, child: rowContent),
                );
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildIndexLeading(BuildContext context, {required bool hovered}) {
    final colors = context.musicFlowColors;
    final playing = isCurrent && !selectionMode;
    final Widget child;
    if (playing) {
      child = _PlayingBars(
        key: const Key('music-flow-song-playing-bars'),
        color: musicFlowSongPlayingColor(context),
      );
    } else if (hovered) {
      child = Icon(AppIcons.play, size: 16, color: colors.ink);
    } else {
      final value = switch (variant) {
        MusicFlowSongRowVariant.albumTrack => song.track ?? index + 1,
        MusicFlowSongRowVariant.topRank => rank ?? index + 1,
        MusicFlowSongRowVariant.standard => index + 1,
      };
      final prominent = variant == MusicFlowSongRowVariant.topRank;
      child = Text(
        '$value',
        textAlign: TextAlign.center,
        style:
            (prominent
                    ? context.musicFlowTypography.title
                    : context.musicFlowTypography.body)
                .copyWith(
                  color: colors.muted,
                  fontWeight: prominent ? FontWeight.w700 : null,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
      );
    }
    return SizedBox(
      width: _kSongRowIndexWidth,
      child: Center(child: child),
    );
  }

  Widget _buildTitleColumn(
    BuildContext context, {
    required bool hovered,
    required String artistText,
    required bool showArtistColumn,
    required bool relaxTitle,
    required bool relaxMetadata,
  }) {
    final loc = AppLocalizations.of(context);
    final colors = context.musicFlowColors;
    final typography = context.musicFlowTypography;
    final playing = isCurrent && !selectionMode;
    final playingColor = musicFlowSongPlayingColor(context);

    final secondary = <Widget>[];
    if (richMetadata) {
      // 首页随机歌曲：歌名 / 歌手 / 音质标签 三行紧凑信息。
      secondary.addAll(<Widget>[
        const SizedBox(height: 2),
        Flexible(
          child: Text(
            artistText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typography.metadata.copyWith(color: colors.muted),
          ),
        ),
        const SizedBox(height: 2),
        Flexible(
          child: Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: MusicFlowMetadataLine(
                items: songMetadataParts(song),
                maxLines: 1,
              ),
            ),
          ),
        ),
      ]);
    } else if (showArtistColumn) {
      // 宽屏：歌手/时长各有独立列，标题副行只放 MF 码率格式信息。
      final bitrate = _bitrateLine(song);
      if (bitrate != null) {
        secondary.addAll(<Widget>[
          const SizedBox(height: 2),
          Flexible(
            child: Text(
              bitrate,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typography.metadata.copyWith(color: colors.muted),
            ),
          ),
        ]);
      }
    } else {
      // 窄屏：把歌手/时长收进标题副行。
      secondary.addAll(<Widget>[
        const SizedBox(height: 2),
        Flexible(
          child: MusicFlowMetadataLine(
            items: <String?>[artistText, song.durationString],
            maxLines: relaxMetadata ? null : metadataMaxLines,
          ),
        ),
      ]);
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        _buildCover(context, hovered: hovered),
        const SizedBox(width: _kSongRowTitleGap),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Flexible(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        song.title,
                        maxLines: relaxTitle ? null : titleMaxLines,
                        overflow: relaxTitle
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: typography.title.copyWith(
                          color: playing ? playingColor : colors.ink,
                          fontWeight: playing ? FontWeight.w600 : null,
                        ),
                      ),
                    ),
                    if (_favorite) ...<Widget>[
                      const SizedBox(width: 4),
                      _SongStatusMarker(
                        icon: AppIcons.heart,
                        label: loc.widgets_song_favorite,
                      ),
                    ],
                    if (_preview) ...<Widget>[
                      const SizedBox(width: 4),
                      _SongStatusMarker(
                        icon: AppIcons.cloud,
                        label: loc.widgets_song_preview,
                      ),
                    ],
                  ],
                ),
              ),
              ...secondary,
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTextColumn(
    BuildContext context,
    double width,
    String text, {
    bool center = false,
  }) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: center ? TextAlign.center : TextAlign.start,
          style: context.musicFlowTypography.body.copyWith(
            color: context.musicFlowColors.muted,
          ),
        ),
      ),
    );
  }

  Widget _buildCover(BuildContext context, {required bool hovered}) {
    final loc = AppLocalizations.of(context);
    final colors = context.musicFlowColors;
    final radius = BorderRadius.circular(_kSongRowCoverRadius);
    final Widget cover = deferCover
        ? DecoratedBox(
            decoration: BoxDecoration(
              color: colors.divider,
              borderRadius: radius,
            ),
          )
        : MusicFlowArtwork(
            coverArtId: coverArtId ?? song.artworkReference,
            semanticLabel: loc.widgets_song_cover_semantics(song.title),
            size: coverSize,
            requestSize: 192,
            borderRadius: radius,
          );
    return SizedBox(
      width: coverSize,
      height: coverSize,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          // MF `.song-cover-wrap` 的柔和投影 `0 2px 8px rgba(0,0,0,.3)`。
          boxShadow: const <BoxShadow>[
            BoxShadow(
              color: Color(0x4D000000),
              offset: Offset(0, 2),
              blurRadius: 8,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              cover,
              // 悬停时封面叠加半透明播放遮罩（MF `.cover-play`）。
              // 仅悬停时构建，避免未悬停的行在图标查找中多出播放图标。
              if (hovered)
                const IgnorePointer(
                  child: ColoredBox(
                    color: Color(0x8C000000),
                    child: Center(
                      child: Icon(AppIcons.play, size: 20, color: Colors.white),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String? _bitrateLine(Song song) {
    final bitRate = song.bitRate;
    if (bitRate == null || bitRate <= 0) return null;
    final suffix = song.suffix?.trim();
    return suffix != null && suffix.isNotEmpty
        ? '${bitRate}kbps · ${suffix.toUpperCase()}'
        : '${bitRate}kbps';
  }

  String _buildSemanticLabel(String artistText, AppLocalizations loc) {
    return <String>[
      if (isCurrent) loc.widgets_song_now_playing,
      song.title,
      artistText,
      song.durationString,
      if (_favorite) loc.widgets_song_favorite,
      if (_preview) loc.widgets_song_preview,
    ].join('，');
  }
}

/// 歌曲行右侧「更多」按钮：
/// - 整行悬停高亮与底部阴影由外层 [MusicFlowHoverFloat] 绘制，范围已覆盖按钮；
/// - 鼠标继续移至按钮本身时，按钮底色加深为主题强调色高亮（同色系更深一档的
///   圆角底板，对齐 Web `SongTable` 的 `.row-btn:hover` 填充），形成两级高亮；
///   鼠标离开按钮后二次高亮淡出，整行高亮仍保持；
/// - 底板常态为同色透明，悬停时同色长出透明度，不再从 `null` 插值，避免闪黑块。
class _SongRowMoreButton extends StatefulWidget {
  const _SongRowMoreButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  State<_SongRowMoreButton> createState() => _SongRowMoreButtonState();
}

class _SongRowMoreButtonState extends State<_SongRowMoreButton> {
  static const BorderRadius _tileRadius = BorderRadius.all(Radius.circular(8));
  bool _hovered = false;

  void _setHovered(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
  }

  @override
  Widget build(BuildContext context) {
    final motion = context.musicFlowMotion;
    final active = _hovered && widget.onPressed != null;
    final tileColor = musicFlowSongRowMoreHoverFill(context);

    return MouseRegion(
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: AnimatedContainer(
        key: const Key('music-flow-song-more-highlight'),
        duration: motion.resolve(context, kMusicFlowHoverTitleDuration),
        curve: motion.easeOut,
        decoration: BoxDecoration(
          color: tileColor.withValues(alpha: active ? 1.0 : 0.0),
          borderRadius: _tileRadius,
        ),
        child: MusicFlowIconButton(
          icon: AppIcons.more,
          label: widget.label,
          onPressed: widget.onPressed,
        ),
      ),
    );
  }
}

/// MF 正在播放跳动条：三根黄色竖条（8/14/8 基准高度、2px 间距）交错起伏。
///
/// 连续动画门控（GPU 智能按需渲染防线）：窗口不可见 / 失焦 / 最小化
/// （`isRenderingActiveProvider`）或系统减少动效时停止 ticker，渲染静态条；
/// 重绘用 [RepaintBoundary] 隔离，不连带整行与列表。
class _PlayingBars extends ConsumerStatefulWidget {
  const _PlayingBars({super.key, required this.color});

  final Color color;

  @override
  ConsumerState<_PlayingBars> createState() => _PlayingBarsState();
}

class _PlayingBarsState extends ConsumerState<_PlayingBars>
    with SingleTickerProviderStateMixin {
  static const Duration _cycle = Duration(milliseconds: 900);
  static const List<double> _phases = <double>[0.0, 0.33, 0.66];
  static const List<double> _maxHeights = <double>[11, 16, 11];
  static const List<double> _minHeights = <double>[5, 8, 5];

  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _cycle);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildBar(int index, double height) {
    return SizedBox(
      width: 3,
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: widget.color,
          borderRadius: BorderRadius.circular(1),
        ),
      ),
    );
  }

  Widget _buildRow(double Function(int index) heightAt) {
    return SizedBox(
      height: 16,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          _buildBar(0, heightAt(0)),
          const SizedBox(width: 2),
          _buildBar(1, heightAt(1)),
          const SizedBox(width: 2),
          _buildBar(2, heightAt(2)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final animate =
        !context.musicFlowReduceMotion && ref.watch(isRenderingActiveProvider);
    if (animate) {
      if (!_controller.isAnimating) _controller.repeat();
    } else if (_controller.isAnimating) {
      _controller.stop();
    }

    final Widget bars;
    if (!animate) {
      bars = _buildRow((index) => index == 1 ? 14.0 : 8.0);
    } else {
      bars = AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = _controller.value;
          return _buildRow((index) {
            final wave =
                0.5 + 0.5 * math.sin((t + _phases[index]) * 2 * math.pi);
            return _minHeights[index] +
                (_maxHeights[index] - _minHeights[index]) * wave;
          });
        },
      );
    }
    return RepaintBoundary(child: bars);
  }
}

class _SongStatusMarker extends StatelessWidget {
  const _SongStatusMarker({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Tooltip(
        message: label,
        child: Icon(icon, size: 14, color: context.musicFlowColors.muted),
      ),
    );
  }
}

/// Backwards-compatible variants used by existing library pages.
enum SongListItemVariant { albumTrack, standard }

/// Compatibility wrapper for call sites that still use [SongListItem].
class SongListItem extends StatelessWidget {
  const SongListItem({
    super.key,
    required this.song,
    required this.index,
    required this.variant,
    this.coverArtId,
    this.contentPadding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 2,
    ),
    this.onTap,
    this.onLongPress,
    this.onMorePressed,
    this.selectionMode = false,
    this.selected = false,
    this.onToggleSelected,
    this.isCurrent = false,
    this.isFavorite,
    this.isPreview,
  });

  final Song song;
  final int index;
  final SongListItemVariant variant;
  final String? coverArtId;
  final EdgeInsetsGeometry contentPadding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMorePressed;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onToggleSelected;
  final bool isCurrent;
  final bool? isFavorite;
  final bool? isPreview;

  @override
  Widget build(BuildContext context) {
    return MusicFlowSongRow(
      song: song,
      index: index,
      variant: switch (variant) {
        SongListItemVariant.albumTrack => MusicFlowSongRowVariant.albumTrack,
        SongListItemVariant.standard => MusicFlowSongRowVariant.standard,
      },
      coverArtId: coverArtId,
      contentPadding: contentPadding,
      onPressed: onTap,
      onLongPress: onLongPress,
      onMorePressed: onMorePressed,
      selectionMode: selectionMode,
      selected: selected,
      onToggleSelected: onToggleSelected,
      isCurrent: isCurrent,
      isFavorite: isFavorite,
      isPreview: isPreview,
    );
  }
}
