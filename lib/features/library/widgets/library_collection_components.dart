import 'dart:async';

import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/data/models/album.dart';
import 'package:musicflow_client/data/models/artist.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/widgets/cover_art_image.dart';

class MusicFlowAlbumTile extends StatelessWidget {
  const MusicFlowAlbumTile({
    super.key,
    required this.album,
    required this.onPressed,
    this.onLongPress,
    this.allowFullText = false,
  });

  final Album album;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;
  final bool allowFullText;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final artist = album.artist?.trim() ?? '';
    final semanticLabel = <String>[
      loc.library_album_semantics(album.name),
      if (artist.isNotEmpty) artist,
      if (album.starred) loc.widgets_song_favorite,
    ].join('，');

    final radius = context.musicFlowRadii.control;
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;
    final meta = <String>[
      if (album.year != null && album.year! > 0) '${album.year}',
      if (album.songCount > 0) loc.discover_track_count('${album.songCount}'),
    ].join(' · ');

    // 与 MF 专辑卡片一致：封面 + 名称 + 艺术家 + 年份/曲目数收进同一张圆角卡片，
    // 鼠标悬停整卡浮起、底部阴影加强、封面轻微放大、标题转强调色。
    return Align(
      alignment: Alignment.center,
      child: MusicFlowHoverFloat(
        borderRadius: radius,
        baseColor: colors.surface,
        hoverColor: colors.raised,
        baseShadows: musicFlowCardRestShadows(context),
        border: Border.all(color: colors.divider),
        builder: (context, hovered) => MusicFlowPressable(
          semanticLabel: semanticLabel,
          pressedOverlayColor: Colors.transparent,
          onPressed: onPressed,
          onLongPress: onLongPress,
          minimumSize: const Size(96, 96),
          borderRadius: radius,
          child: ClipRRect(
            borderRadius: radius,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                AspectRatio(
                  aspectRatio: 1,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      MusicFlowHoverScale(
                        hovered: hovered,
                        scale: 1.05,
                        child: CoverArtImage(
                          coverArtId: album.coverArt,
                          requestSize: 420,
                          fit: BoxFit.cover,
                          semanticLabel: loc.discover_cover_semantics(
                            album.name,
                          ),
                        ),
                      ),
                      if (album.starred)
                        PositionedDirectional(
                          start: context.musicFlowSpacing.xs,
                          bottom: context.musicFlowSpacing.xs,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.surface,
                              borderRadius: context.musicFlowRadii.pill,
                              border: Border.all(color: colors.controlBoundary),
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(
                                context.musicFlowSpacing.xxs,
                              ),
                              child: Icon(
                                AppIcons.heart,
                                size: 16,
                                color: colors.error,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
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
                        child: Text(
                          album.name,
                          maxLines: allowFullText ? null : 1,
                          overflow: allowFullText
                              ? null
                              : TextOverflow.ellipsis,
                        ),
                      ),
                      if (artist.isNotEmpty) ...<Widget>[
                        SizedBox(height: context.musicFlowSpacing.xxs),
                        Text(
                          artist,
                          maxLines: allowFullText ? null : 1,
                          overflow: allowFullText
                              ? null
                              : TextOverflow.ellipsis,
                          style: context.musicFlowTypography.metadata.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                      if (meta.isNotEmpty) ...<Widget>[
                        SizedBox(height: context.musicFlowSpacing.xxs),
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.musicFlowTypography.metadata.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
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

class MusicFlowAlbumRow extends StatelessWidget {
  const MusicFlowAlbumRow({
    super.key,
    required this.album,
    required this.onPressed,
    this.onLongPress,
    this.contentPadding,
    this.allowFullText = true,
  });

  final Album album;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry? contentPadding;
  final bool allowFullText;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final artist = album.artist?.trim() ?? '';
    final radius = context.musicFlowRadii.control;
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;
    return MusicFlowHoverFloat(
      borderRadius: radius,
      hoverColor: colors.raised,
      builder: (context, hovered) => MusicFlowPressable(
        semanticLabel: <String>[
          loc.library_album_semantics(album.name),
          if (artist.isNotEmpty) artist,
          if (album.starred) loc.widgets_song_favorite,
        ].join('，'),
        pressedOverlayColor: Colors.transparent,
        onPressed: onPressed,
        onLongPress: onLongPress,
        minimumSize: Size(
          double.infinity,
          context.musicFlowInteraction.expandedSongRowHeight,
        ),
        borderRadius: radius,
        child: Padding(
          padding:
              contentPadding ??
              EdgeInsets.symmetric(
                horizontal: context.musicFlowPageHorizontalPadding,
                vertical: context.musicFlowSpacing.xs,
              ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              ClipRRect(
                borderRadius: context.musicFlowRadii.detail,
                child: MusicFlowHoverScale(
                  hovered: hovered,
                  child: CoverArtImage(
                    coverArtId: album.coverArt,
                    size: 72,
                    requestSize: 240,
                    semanticLabel: loc.discover_cover_semantics(album.name),
                  ),
                ),
              ),
              SizedBox(width: context.musicFlowSpacing.sm),
              Expanded(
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
                      child: Text(
                        album.name,
                        maxLines: allowFullText ? null : 2,
                        overflow: allowFullText
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                      ),
                    ),
                    if (artist.isNotEmpty) ...<Widget>[
                      SizedBox(height: context.musicFlowSpacing.xxs),
                      Text(
                        artist,
                        maxLines: allowFullText ? null : 1,
                        overflow: allowFullText
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: context.musicFlowTypography.body.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: context.musicFlowSpacing.xs),
              if (album.starred)
                Icon(AppIcons.heart, size: 18, color: colors.error),
              SizedBox(width: context.musicFlowSpacing.xs),
              Icon(AppIcons.chevronRight, size: 20, color: colors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class MusicFlowArtistRow extends StatelessWidget {
  const MusicFlowArtistRow({
    super.key,
    required this.artist,
    required this.onPressed,
    this.onLongPress,
    this.contentPadding,
  });

  final Artist artist;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final albumCount = artist.albumCount;
    final radius = context.musicFlowRadii.control;
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;
    return MusicFlowHoverFloat(
      borderRadius: radius,
      hoverColor: colors.raised,
      builder: (context, hovered) => MusicFlowPressable(
        semanticLabel: <String>[
          loc.library_artist_semantics(artist.name),
          if (albumCount != null)
            loc.library_album_count(albumCount.toString()),
        ].join('，'),
        pressedOverlayColor: Colors.transparent,
        onPressed: onPressed,
        onLongPress: onLongPress,
        minimumSize: Size(
          double.infinity,
          context.musicFlowInteraction.expandedSongRowHeight,
        ),
        borderRadius: radius,
        child: Padding(
          padding:
              contentPadding ??
              EdgeInsets.symmetric(
                horizontal: context.musicFlowPageHorizontalPadding,
                vertical: context.musicFlowSpacing.xs,
              ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              ClipOval(
                child: MusicFlowHoverScale(
                  hovered: hovered,
                  child: _ArtistImage(artist: artist),
                ),
              ),
              SizedBox(width: context.musicFlowSpacing.sm),
              Expanded(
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
                      child: Text(artist.name),
                    ),
                    if (albumCount != null) ...<Widget>[
                      SizedBox(height: context.musicFlowSpacing.xxs),
                      Text(
                        loc.library_album_count(albumCount.toString()),
                        style: context.musicFlowTypography.metadata.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: context.musicFlowSpacing.xs),
              Icon(AppIcons.chevronRight, size: 20, color: colors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// 与 MF 艺术家卡片一致的整卡样式：
/// 圆形头像 + 名称 + 专辑数收进同一张圆角卡片，悬停整卡浮起并加强底部阴影。
class MusicFlowArtistTile extends StatelessWidget {
  const MusicFlowArtistTile({
    super.key,
    required this.artist,
    required this.onPressed,
    this.onLongPress,
  });

  final Artist artist;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final albumCount = artist.albumCount;
    final radius = context.musicFlowRadii.control;
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;
    final coverArt = artist.coverArt?.trim() ?? '';

    return Align(
      alignment: Alignment.center,
      child: MusicFlowHoverFloat(
        borderRadius: radius,
        baseColor: colors.surface,
        hoverColor: colors.raised,
        baseShadows: musicFlowCardRestShadows(context),
        border: Border.all(color: colors.divider),
        builder: (context, hovered) => MusicFlowPressable(
          semanticLabel: <String>[
            loc.library_artist_semantics(artist.name),
            if (albumCount != null)
              loc.library_album_count(albumCount.toString()),
          ].join('，'),
          pressedOverlayColor: Colors.transparent,
          onPressed: onPressed,
          onLongPress: onLongPress,
          minimumSize: const Size(96, 96),
          borderRadius: radius,
          child: ClipRRect(
            borderRadius: radius,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final avatarSize =
                      (constraints.maxWidth.isFinite
                              ? constraints.maxWidth
                              : 96.0)
                          .clamp(72.0, 120.0);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      DecoratedBox(
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: Color(0x59000000), // rgba(0,0,0,0.35)
                              offset: Offset(0, 4),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                        child: SizedBox.square(
                          dimension: avatarSize,
                          child: ClipOval(
                            child: MusicFlowHoverScale(
                              hovered: hovered,
                              child: coverArt.isEmpty
                                  ? ColoredBox(
                                      color: colors.raised,
                                      child: Center(
                                        child: Icon(
                                          AppIcons.profile,
                                          size: avatarSize * 0.34,
                                          color: colors.muted,
                                        ),
                                      ),
                                    )
                                  : CoverArtImage(
                                      coverArtId: coverArt,
                                      size: avatarSize,
                                      requestSize: 240,
                                      fit: BoxFit.cover,
                                      semanticLabel: loc
                                          .library_artist_image_semantics(
                                            artist.name,
                                          ),
                                    ),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(height: context.musicFlowSpacing.sm),
                      AnimatedDefaultTextStyle(
                        duration: motion.resolve(
                          context,
                          kMusicFlowHoverTitleDuration,
                        ),
                        curve: motion.easeOut,
                        style: context.musicFlowTypography.title.copyWith(
                          color: hovered ? colors.accent : colors.ink,
                        ),
                        child: Text(
                          artist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),
                      ),
                      if (albumCount != null) ...<Widget>[
                        SizedBox(height: context.musicFlowSpacing.xxs),
                        Text(
                          loc.library_album_count(albumCount.toString()),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: context.musicFlowTypography.metadata.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ArtistImage extends StatelessWidget {
  const _ArtistImage({required this.artist});

  final Artist artist;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final coverArt = artist.coverArt?.trim() ?? '';
    if (coverArt.isEmpty) {
      return ColoredBox(
        color: context.musicFlowColors.raised,
        child: SizedBox.square(
          dimension: 56,
          child: Center(
            child: Icon(
              AppIcons.profile,
              size: 24,
              color: context.musicFlowColors.muted,
            ),
          ),
        ),
      );
    }
    return CoverArtImage(
      coverArtId: coverArt,
      size: 56,
      requestSize: 192,
      semanticLabel: loc.library_artist_image_semantics(artist.name),
    );
  }
}

class MusicFlowLibrarySectionLabel extends StatelessWidget {
  const MusicFlowLibrarySectionLabel({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.musicFlowColors.canvas,
          border: Border(
            bottom: BorderSide(color: context.musicFlowColors.divider),
          ),
        ),
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            context.musicFlowPageHorizontalPadding,
            context.musicFlowSpacing.xs,
            44,
            context.musicFlowSpacing.xs,
          ),
          child: Text(
            label,
            style: context.musicFlowTypography.label.copyWith(
              color: context.musicFlowColors.accent,
            ),
          ),
        ),
      ),
    );
  }
}

typedef MusicFlowAzRevealBuilder =
    Widget Function(BuildContext context, double opacity, bool visible);

/// Reveals the alphabetical rail while the user scrolls or touches its edge.
///
/// The rail remains laid out while visually hidden so the first drag can jump
/// immediately instead of merely revealing the control for a second gesture.
class MusicFlowAzIndexReveal extends StatefulWidget {
  const MusicFlowAzIndexReveal({
    super.key,
    required this.builder,
    this.enabled = true,
  });

  final MusicFlowAzRevealBuilder builder;
  final bool enabled;

  @override
  State<MusicFlowAzIndexReveal> createState() => _MusicFlowAzIndexRevealState();
}

class _MusicFlowAzIndexRevealState extends State<MusicFlowAzIndexReveal> {
  static const Duration _lingerDuration = Duration(milliseconds: 1200);
  static const double _edgeActivationWidth = 40;

  Timer? _hideTimer;
  bool _visible = false;
  bool _pointerActive = false;

  @override
  void didUpdateWidget(covariant MusicFlowAzIndexReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _hideTimer?.cancel();
      _pointerActive = false;
      _visible = false;
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  void _reveal() {
    if (!widget.enabled || !mounted) return;
    _hideTimer?.cancel();
    if (!_visible) setState(() => _visible = true);
    if (_pointerActive) return;
    _hideTimer = Timer(_lingerDuration, () {
      if (mounted) setState(() => _visible = false);
    });
  }

  void _beginPointer(PointerDownEvent event, double width) {
    if (!widget.enabled ||
        event.localPosition.dx < width - _edgeActivationWidth) {
      return;
    }
    _pointerActive = true;
    _reveal();
  }

  void _endPointer() {
    if (!_pointerActive) return;
    _pointerActive = false;
    _reveal();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.builder(context, 0, false);
    return LayoutBuilder(
      builder: (context, constraints) {
        return Listener(
          onPointerDown: (event) => _beginPointer(event, constraints.maxWidth),
          onPointerUp: (_) => _endPointer(),
          onPointerCancel: (_) => _endPointer(),
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollStartNotification ||
                  notification is ScrollUpdateNotification ||
                  notification is UserScrollNotification) {
                _reveal();
              }
              return false;
            },
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: _visible ? 1 : 0),
              duration: context.musicFlowMotion.resolve(
                context,
                context.musicFlowMotion.feedback,
              ),
              curve: context.musicFlowMotion.easeOut,
              builder: (context, opacity, _) {
                return widget.builder(context, opacity, opacity > 0.01);
              },
            ),
          ),
        );
      },
    );
  }
}

class MusicFlowMediaListSkeleton extends StatelessWidget {
  const MusicFlowMediaListSkeleton({
    super.key,
    this.circle = false,
    this.count = 8,
  });

  final bool circle;
  final int count;

  @override
  Widget build(BuildContext context) {
    final rows = List<Widget>.generate(
      count,
      (index) => Padding(
        padding: EdgeInsets.symmetric(
          horizontal: context.musicFlowPageHorizontalPadding,
          vertical: context.musicFlowSpacing.xs,
        ),
        child: Row(
          children: <Widget>[
            circle
                ? const MusicFlowSkeleton.circle(size: 56)
                : MusicFlowSkeleton(
                    width: 56,
                    height: 56,
                    borderRadius: context.musicFlowRadii.detail,
                  ),
            SizedBox(width: context.musicFlowSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  MusicFlowSkeleton.line(
                    width: 168 + (index % 3) * 24,
                    height: 16,
                  ),
                  SizedBox(height: context.musicFlowSpacing.xs),
                  MusicFlowSkeleton.line(width: 88 + (index % 2) * 32),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    // 自适应高度上下文:
    // - 有界(如 Expanded/页面主体):沿用 ListView 填满剩余空间;
    // - 无界(如嵌在另一个 ListView 的 children 里):ListView 会因
    //   「Vertical viewport was given unbounded height」直接崩,
    //   改用 Column 按内容收缩。
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedHeight) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          );
        }
        return ListView.builder(
          physics: const NeverScrollableScrollPhysics(),
          itemCount: count,
          itemBuilder: (context, index) => rows[index],
        );
      },
    );
  }
}

class MusicFlowAlbumGridSkeleton extends StatelessWidget {
  const MusicFlowAlbumGridSkeleton({super.key, this.count = 8});

  final int count;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final extent = textScale >= 1.6 ? 300.0 : 190.0;
    return GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        context.musicFlowPageHorizontalPadding,
        context.musicFlowSpacing.sm,
        context.musicFlowPageHorizontalPadding,
        context.musicFlowSpacing.lg,
      ),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: extent,
        childAspectRatio: 0.68,
        crossAxisSpacing: context.musicFlowSpacing.sm,
        mainAxisSpacing: context.musicFlowSpacing.sm,
      ),
      itemCount: count,
      itemBuilder: (context, index) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: MusicFlowSkeleton(
              height: double.infinity,
              borderRadius: context.musicFlowRadii.control,
            ),
          ),
          SizedBox(height: context.musicFlowSpacing.xs),
          MusicFlowSkeleton.line(width: 120 + (index % 3) * 18, height: 16),
          SizedBox(height: context.musicFlowSpacing.xs),
          MusicFlowSkeleton.line(width: 72 + (index % 2) * 24),
        ],
      ),
    );
  }
}
