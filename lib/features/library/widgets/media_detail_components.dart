import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/data/models/album.dart';
import 'package:musicflow_client/providers/ui/palette_provider.dart';
import 'package:musicflow_client/widgets/cover_art_image.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/features/library/utils/library_sorting.dart';

Future<SongSortOption?> showMediaSongSortSheet({
  required BuildContext context,
  required SongSortOption current,
}) {
  final loc = AppLocalizations.of(context);
  return showMusicFlowBottomSheet<SongSortOption>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheetContext) => MusicFlowBottomSheet(
      title: loc.library_song_sort,
      subtitle: loc.library_song_sort_current(current.label(loc)),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final option in selectableSongSortOptions)
              MusicFlowActionRow(
                icon: AppIcons.sort,
                title: option.label(loc),
                selected: option == current,
                trailing: option == current
                    ? Icon(
                        AppIcons.check,
                        color: sheetContext.musicFlowColors.accent,
                      )
                    : null,
                onPressed: () => Navigator.of(sheetContext).pop(option),
              ),
          ],
        ),
      ),
    ),
  );
}

class MediaDetailHeaderSurface extends ConsumerWidget {
  const MediaDetailHeaderSurface({
    super.key,
    required this.child,
    this.coverArtId,
    this.useContentTint = true,
  });

  final Widget child;
  final String? coverArtId;
  final bool useContentTint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.musicFlowColors;
    final normalizedCoverArtId = coverArtId?.trim() ?? '';
    final palette = useContentTint && normalizedCoverArtId.isNotEmpty
        ? ref
              .watch(
                mediaPaletteProvider(
                  MediaPaletteRequest.coverReference(normalizedCoverArtId),
                ),
              )
              .valueOrNull
        : null;
    final paletteColor =
        palette?.dominantColor?.color ??
        palette?.vibrantColor?.color ??
        palette?.mutedColor?.color;
    final background = useContentTint
        ? mediaDetailHeaderBackgroundColor(context, paletteColor)
        : colors.canvas;
    final motion = context.musicFlowMotion;

    return AnimatedContainer(
      key: const ValueKey<String>('media-detail-header-surface'),
      duration: motion.resolve(context, motion.state),
      curve: motion.easeOut,
      decoration: BoxDecoration(
        color: background,
        border: Border(bottom: BorderSide(color: colors.divider)),
      ),
      child: child,
    );
  }
}

/// Builds a restrained artwork tint while keeping MusicFlow text readable.
///
/// The fallback seed is [MusicFlowColors.contentTint], so missing artwork and
/// extraction failures retain the same stable visual identity. Tint strength
/// is reduced until both primary and secondary text meet WCAG AA.
Color mediaDetailHeaderBackgroundColor(BuildContext context, Color? seed) {
  final colors = context.musicFlowColors;
  final tint = seed ?? colors.contentTint;
  var strength = Theme.of(context).brightness == Brightness.dark ? 0.24 : 0.16;

  for (var attempt = 0; attempt < 10; attempt += 1) {
    final candidate = Color.alphaBlend(
      tint.withValues(alpha: strength),
      colors.canvas,
    );
    final inkRatio = MusicFlowColors.contrastRatio(colors.ink, candidate);
    final mutedRatio = MusicFlowColors.contrastRatio(colors.muted, candidate);
    if (inkRatio >= 4.5 && mutedRatio >= 4.5) {
      return candidate;
    }
    strength *= 0.65;
  }

  return colors.canvas;
}

class MediaDetailArtwork extends StatelessWidget {
  const MediaDetailArtwork({
    super.key,
    required this.coverArtId,
    required this.semanticLabel,
    this.heroTag,
    this.circular = false,
    this.requestSize = 720,
  });

  final String? coverArtId;
  final String semanticLabel;
  final Object? heroTag;
  final bool circular;
  final int requestSize;

  @override
  Widget build(BuildContext context) {
    Widget artwork = CoverArtImage(
      coverArtId: coverArtId,
      requestSize: requestSize,
      fit: BoxFit.cover,
      semanticLabel: semanticLabel,
    );
    artwork = circular
        ? ClipOval(child: artwork)
        : ClipRRect(
            borderRadius: context.musicFlowRadii.surface,
            child: artwork,
          );

    if (heroTag != null) {
      artwork = Hero(tag: heroTag!, child: artwork);
    }

    return artwork;
  }
}

class MediaDetailSectionSwitcher extends StatelessWidget {
  const MediaDetailSectionSwitcher({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.musicFlowColors.canvas,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: context.musicFlowSpacing.md,
          vertical: context.musicFlowSpacing.xs,
        ),
        child: Row(
          children: <Widget>[
            for (var index = 0; index < labels.length; index++) ...<Widget>[
              if (index > 0) SizedBox(width: context.musicFlowSpacing.xs),
              Expanded(
                child: MusicFlowPressable(
                  semanticLabel: labels[index],
                  selected: index == selectedIndex,
                  onPressed: () => onSelected(index),
                  minimumSize: const Size(double.infinity, 48),
                  child: Ink(
                    decoration: BoxDecoration(
                      color: index == selectedIndex
                          ? context.musicFlowColors.accent.withValues(
                              alpha: 0.12,
                            )
                          : Colors.transparent,
                      borderRadius: context.musicFlowRadii.control,
                    ),
                    child: Center(
                      child: Text(
                        labels[index],
                        style: context.musicFlowTypography.label.copyWith(
                          color: index == selectedIndex
                              ? context.musicFlowColors.accent
                              : context.musicFlowColors.ink,
                          fontWeight: index == selectedIndex
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class MediaDetailAlbumTile extends StatelessWidget {
  const MediaDetailAlbumTile({
    super.key,
    required this.album,
    required this.onPressed,
    required this.onLongPress,
  });

  final Album album;
  final VoidCallback onPressed;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    final metadata = <String>[
      if (album.year != null) '${album.year}',
      loc.discover_track_count(album.songCount.toString()),
    ].join(' · ');

    final radius = context.musicFlowRadii.control;
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;
    // 与 MF 专辑卡片一致的整卡样式：封面 + 信息区包在同一张圆角卡片里，
    // 常态有底部阴影，悬停整卡浮起并加强底部阴影。
    return Align(
      alignment: Alignment.center,
      child: MusicFlowHoverFloat(
        borderRadius: radius,
        baseColor: colors.surface,
        hoverColor: colors.raised,
        baseShadows: musicFlowCardRestShadows(context),
        border: Border.all(color: colors.divider),
        builder: (context, hovered) => MusicFlowPressable(
          semanticLabel: loc.library_album_metadata_semantics(
            album.name,
            metadata,
          ),
          pressedOverlayColor: Colors.transparent,
          onPressed: onPressed,
          onLongPress: onLongPress,
          minimumSize: const Size(double.infinity, 64),
          borderRadius: radius,
          child: ClipRRect(
            borderRadius: radius,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                AspectRatio(
                  aspectRatio: 1,
                  child: MusicFlowHoverScale(
                    hovered: hovered,
                    scale: 1.05,
                    child: MediaDetailArtwork(
                      coverArtId: album.coverArt,
                      semanticLabel: loc.discover_cover_semantics(album.name),
                      heroTag: 'album-cover-${album.id}',
                      requestSize: 480,
                    ),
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
                        child: Text(album.name, maxLines: 2),
                      ),
                      SizedBox(height: context.musicFlowSpacing.xxs),
                      Text(
                        metadata,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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

class MediaDetailLoadingView extends StatelessWidget {
  const MediaDetailLoadingView({super.key, this.circularArtwork = false});

  final bool circularArtwork;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.all(context.musicFlowSpacing.md),
      children: <Widget>[
        Center(
          child: circularArtwork
              ? const MusicFlowSkeleton.circle(size: 160)
              : const SizedBox.square(
                  dimension: 220,
                  child: MusicFlowSkeleton(
                    height: 220,
                    borderRadius: BorderRadius.all(Radius.circular(16)),
                  ),
                ),
        ),
        SizedBox(height: context.musicFlowSpacing.lg),
        const MusicFlowSkeleton.line(width: 220, height: 28),
        SizedBox(height: context.musicFlowSpacing.sm),
        const MusicFlowSkeleton.line(width: 160),
        SizedBox(height: context.musicFlowSpacing.lg),
        for (var index = 0; index < 6; index++) ...<Widget>[
          Row(
            children: <Widget>[
              const MusicFlowSkeleton.circle(),
              SizedBox(width: context.musicFlowSpacing.sm),
              const Expanded(child: MusicFlowSkeleton.line(height: 18)),
            ],
          ),
          SizedBox(height: context.musicFlowSpacing.md),
        ],
      ],
    );
  }
}

class MediaLoadNotice extends StatelessWidget {
  const MediaLoadNotice({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    return Semantics(
      container: true,
      label: message,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.musicFlowColors.raised,
          borderRadius: context.musicFlowRadii.control,
          border: Border.all(color: context.musicFlowColors.controlBoundary),
        ),
        child: Padding(
          padding: EdgeInsets.all(context.musicFlowSpacing.sm),
          child: Row(
            children: <Widget>[
              Icon(
                AppIcons.wifiOff,
                size: 20,
                color: context.musicFlowColors.warning,
              ),
              SizedBox(width: context.musicFlowSpacing.xs),
              Expanded(
                child: Text(message, style: context.musicFlowTypography.body),
              ),
              SizedBox(width: context.musicFlowSpacing.xs),
              MusicFlowButton.ghost(
                label: loc.widgets_retry,
                onPressed: onRetry,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
