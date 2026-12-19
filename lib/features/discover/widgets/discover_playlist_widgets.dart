import 'package:flutter/material.dart';
import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/utils/cover_ref_security.dart';
import 'package:musicflow_client/data/models/playlist.dart';
import 'package:musicflow_client/widgets/cover_art_image.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';

class DiscoverPlaylistTile extends StatelessWidget {
  const DiscoverPlaylistTile({
    super.key,
    required this.playlist,
    required this.onPressed,
    this.onLongPress,
  });

  final Playlist playlist;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final radius = context.musicFlowRadii.control;
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 72),
      child: MusicFlowHoverFloat(
        borderRadius: radius,
        hoverColor: colors.raised,
        builder: (context, hovered) => MusicFlowPressable(
          semanticLabel:
              '${playlist.name}，'
              '${loc.discover_track_count('${playlist.songCount}')}',
          pressedOverlayColor: Colors.transparent,
          onPressed: onPressed,
          onLongPress: onLongPress,
          minimumSize: const Size(double.infinity, 72),
          borderRadius: radius,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.musicFlowSpacing.xs,
              vertical: context.musicFlowSpacing.xs,
            ),
            child: Row(
              children: <Widget>[
                SizedBox.square(
                  dimension: context.musicFlowInteraction.minimumTouchTarget,
                  child: ClipRRect(
                    borderRadius: radius,
                    // 与其它库一致使用 CoverArtImage 封面加载规范：
                    // coverArt 非空(如 pl-<id>)显示封面，否则回退歌单图标。
                    child: MusicFlowHoverScale(
                      hovered: hovered,
                      child:
                          playlist.coverArt != null &&
                              playlist.coverArt!.isNotEmpty
                          ? CoverArtImage(
                              coverArtId: playlist.coverArt,
                              size: context
                                  .musicFlowInteraction
                                  .minimumTouchTarget,
                              requestSize: 160,
                              fit: BoxFit.cover,
                              semanticLabel: loc.discover_cover_semantics(
                                playlist.name,
                              ),
                            )
                          : Center(
                              child: Icon(
                                AppIcons.playlist,
                                size: 24,
                                color: colors.accent,
                              ),
                            ),
                    ),
                  ),
                ),
                SizedBox(width: context.musicFlowSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      AnimatedDefaultTextStyle(
                        duration: motion.resolve(
                          context,
                          kMusicFlowHoverTitleDuration,
                        ),
                        curve: motion.easeOut,
                        style: context.musicFlowTypography.title.copyWith(
                          color: hovered ? colors.accent : colors.ink,
                        ),
                        child: Text(playlist.name),
                      ),
                      SizedBox(height: context.musicFlowSpacing.xxs),
                      Text(
                        '${loc.discover_track_count('${playlist.songCount}')} · ${playlist.durationString}',
                        style: context.musicFlowTypography.metadata.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DiscoverPlaylistLoading extends StatelessWidget {
  const DiscoverPlaylistLoading({super.key, this.count = 3});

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

/// 封面在上的歌单卡片(标题在下、歌曲数在底),与相册卡片同款样式。
/// [coverArtId] 走 getCoverArt(pl- 前缀的 id),[coverUrl] 为远程封面(经 trusted-url 放行)。
class DiscoverPlaylistCard extends StatelessWidget {
  const DiscoverPlaylistCard({
    super.key,
    required this.title,
    this.subtitle,
    this.coverArtId,
    this.coverUrl,
    required this.onPressed,
    this.onLongPress,
    this.onPlay,
    this.loading = false,
    this.width = 160,
    this.isNowPlaying = false,
    this.isPlaying = false,
    this.onTogglePlayback,
    this.alwaysFresh = false,
  });

  final String title;
  final String? subtitle;
  final String? coverArtId;
  final String? coverUrl;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;

  /// 封面右下角半透明播放按钮：点击直接播放该歌单。
  /// 移动端（compact）常驻显示，桌面端鼠标悬停封面时才显示。
  final VoidCallback? onPlay;

  final bool loading;
  final double width;

  /// 该歌单是否正在播放：右下角按钮改为常亮的暂停/继续按钮，语义标签追加「正在播放」。
  final bool isNowPlaying;

  /// 当前有效播放目标是否处于播放中（仅 [isNowPlaying] 为真时用于切换暂停/播放图标）。
  final bool isPlaying;

  /// 正在播放时封面右下角按钮的动作：暂停/继续当前播放。
  final VoidCallback? onTogglePlayback;

  /// 动态歌单（今日漫游/每日推荐/本地推荐/随机歌曲）封面每日变化，传 true
  /// 使封面不读不写离线缓存，冷启动每次重拉。
  final bool alwaysFresh;

  String? get _effectiveCoverRef {
    if (coverArtId != null && coverArtId!.isNotEmpty) return coverArtId;
    if (coverUrl != null && coverUrl!.isNotEmpty) {
      return tryToTrustedCoverUrlRef(coverUrl);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final coverRef = _effectiveCoverRef;
    final semanticLabel = <String>[
      title,
      if (subtitle != null && subtitle!.isNotEmpty) subtitle!,
      if (isNowPlaying) loc.widgets_song_now_playing,
    ].join('，');

    final radius = context.musicFlowRadii.surface;
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;

    return SizedBox(
      width: width,
      child: Align(
        alignment: Alignment.topLeft,
        child: MusicFlowHoverFloat(
          borderRadius: radius,
          baseColor: colors.surface,
          hoverColor: colors.raised,
          baseShadows: musicFlowCardRestShadows(context),
          border: Border.all(color: colors.divider),
          builder: (context, hovered) => Semantics(
            label: semanticLabel,
            child: MusicFlowPressable(
              pressedOverlayColor: Colors.transparent,
              onPressed: onPressed,
              onLongPress: onLongPress,
              minimumSize: Size(width, width),
              borderRadius: radius,
              child: ClipRRect(
                borderRadius: radius,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    AspectRatio(
                      aspectRatio: 1,
                      child: Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          MusicFlowHoverScale(
                            hovered: hovered,
                            child: coverRef != null
                                ? CoverArtImage(
                                    coverArtId: coverRef,
                                    size: width,
                                    requestSize: 320,
                                    fit: BoxFit.cover,
                                    alwaysFresh: alwaysFresh,
                                    semanticLabel: loc.discover_cover_semantics(
                                      title,
                                    ),
                                  )
                                : Container(
                                    color: colors.surface,
                                    child: Center(
                                      child: Icon(
                                        AppIcons.playlist,
                                        size: width * 0.3,
                                        color: colors.accent,
                                      ),
                                    ),
                                  ),
                          ),
                          // 封面下沿 → 信息条的渐变遮罩（封面/标题/数量连成一体）。
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: kMusicFlowCoverInfoScrimHeight,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: musicFlowCoverScrimGradient(
                                    context,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (loading)
                            Container(
                              color: Colors.black45,
                              child: const Center(
                                child: CircularProgressIndicator(
                                  strokeWidth: 3,
                                ),
                              ),
                            ),
                          // 封面右下角半透明按钮：
                          // - 未在播放：播放按钮（移动端/卡片悬停时显示）；
                          // - 正在播放：常亮显示的暂停/继续按钮（不依赖悬停）。
                          if (onPlay != null)
                            _PlaylistCoverPlayButton(
                              coverSize: width,
                              onPlay: onPlay!,
                              isNowPlaying: isNowPlaying,
                              isPlaying: isPlaying,
                              cardHovered: hovered,
                              onTogglePlayback: onTogglePlayback,
                            ),
                        ],
                      ),
                    ),
                    // 信息条：渐变底 + 歌单名 + 数量，与封面同属一张卡片整体。
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: musicFlowCoverInfoGradient(context),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            AnimatedDefaultTextStyle(
                              duration: motion.resolve(
                                context,
                                kMusicFlowHoverTitleDuration,
                              ),
                              curve: motion.easeOut,
                              style: context.musicFlowTypography.title.copyWith(
                                color: hovered ? colors.accent : colors.ink,
                              ),
                              // 歌单名只显示一行,过长截断。
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (subtitle != null &&
                                subtitle!.isNotEmpty) ...<Widget>[
                              SizedBox(height: context.musicFlowSpacing.xxs),
                              Text(
                                subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.musicFlowTypography.metadata
                                    .copyWith(color: colors.muted),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DiscoverPlaylistCardLoading extends StatelessWidget {
  const DiscoverPlaylistCardLoading({super.key, this.width = 160});

  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          MusicFlowSkeleton(
            width: width,
            height: width,
            borderRadius: context.musicFlowRadii.surface,
          ),
          SizedBox(height: context.musicFlowSpacing.xs),
          MusicFlowSkeleton.line(height: 14),
          SizedBox(height: context.musicFlowSpacing.xxs),
          MusicFlowSkeleton.line(width: width * 0.6, height: 12),
        ],
      ),
    );
  }
}

/// 封面右下角半透明按钮：
/// - 未在播放：移动端（compact）常驻显示，桌面端鼠标悬停封面时才显示；
/// - 正在播放：常亮显示暂停/继续按钮（播放中显示暂停图标，暂停后显示播放图标）。
class _PlaylistCoverPlayButton extends StatefulWidget {
  const _PlaylistCoverPlayButton({
    required this.coverSize,
    required this.onPlay,
    required this.isNowPlaying,
    required this.isPlaying,
    this.cardHovered = false,
    this.onTogglePlayback,
  });

  final double coverSize;
  final VoidCallback onPlay;
  final bool isNowPlaying;
  final bool isPlaying;

  /// 整个歌单卡片是否处于悬停态（悬停卡片任意位置都显示播放按钮）。
  final bool cardHovered;
  final VoidCallback? onTogglePlayback;

  @override
  State<_PlaylistCoverPlayButton> createState() =>
      _PlaylistCoverPlayButtonState();
}

class _PlaylistCoverPlayButtonState extends State<_PlaylistCoverPlayButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final compact =
        context.musicFlowWindowClass == MusicFlowWindowClass.compact;
    final toggleMode = widget.isNowPlaying && widget.onTogglePlayback != null;
    // 正在播放时按钮常亮；否则移动端/触屏常驻（安卓平板、横屏宽度 ≥600
    // 也属于触屏，不能只按 compact 宽度判断，否则 hover 永远不触发、按钮
    // 不可见也点不到）、桌面端 hover 卡片或按钮时显示。
    final visible =
        toggleMode ||
        compact ||
        context.musicFlowTouchPlatform ||
        _hovered ||
        widget.cardHovered;
    final active = toggleMode && widget.isPlaying;

    // 按钮直径随封面等比缩放（160 基准：44）。
    final buttonSize = (widget.coverSize * 0.275).clamp(32.0, 64.0);
    final iconSize = buttonSize * 0.5;

    return Positioned(
      right: widget.coverSize * 0.055,
      bottom: widget.coverSize * 0.055,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 150),
          opacity: visible ? 1 : 0,
          child: IgnorePointer(
            ignoring: !visible,
            child: MusicFlowIconButton(
              label: toggleMode
                  ? (active ? loc.player_pause : loc.widgets_play)
                  : loc.discover_play_playlist,
              onPressed: toggleMode ? widget.onTogglePlayback : widget.onPlay,
              icon: active ? AppIcons.pause : AppIcons.play,
              iconSize: iconSize,
              backgroundColor: Colors.black45,
              foregroundColor: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}
