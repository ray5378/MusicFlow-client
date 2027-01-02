import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/entity_control.dart';
import '../logic/haos_format.dart';
import '../logic/haos_strings.dart';
import '../logic/icon_map.dart';
import '../logic/icon_wall.dart';
import '../models/haos_models.dart';
import '../state/haos_controller.dart';
import 'entity_control.dart';
import 'haos_camera.dart';
import 'haos_entry_hover_float.dart';
import 'haos_icon.dart';
import 'haos_ui.dart';

/// 图标墙单元格（tile/button）：镜像 Web 端 IconWallCell.vue。
class IconWallCell extends ConsumerStatefulWidget {
  const IconWallCell({
    super.key,
    required this.card,
    required this.strings,
    this.cellWidth = 0,
    this.editing = false,
    this.preview = false,
    this.cellHeight,
  });

  final HaosCard card;
  final HaosStrings strings;
  final double cellWidth;
  final double? cellHeight;
  final bool editing;
  final bool preview;

  @override
  ConsumerState<IconWallCell> createState() => _IconWallCellState();
}

class _IconWallCellState extends ConsumerState<IconWallCell> {
  bool _pressed = false;
  Timer? _pressedTimer;

  @override
  void dispose() {
    _pressedTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final card = widget.card;
    final entityId = (card.entities ?? const <String>[]).isNotEmpty
        ? card.entities!.first
        : '';
    final state = ref.watch(haosControllerProvider);
    final entity = entityId.isEmpty ? null : state.entities[entityId];
    // 缓存占位实体（state 空串）或实时快照未到且无缓存元数据：状态未刷新，
    // 显示占位文本并禁用点击控制（不用旧状态/实体 ID 误导用户）。
    final pending =
        (entity != null && entity.state.isEmpty) ||
        (entity == null && !state.entitiesLive);
    final entityOv = state.dashboard.entityOverrides[entityId];
    final cardRow = card.rows?[entityId];
    final colors = context.musicFlowColors;

    final showName = card.showName != false;
    final showIcon = card.showIcon != false;
    final showState = card.showState == true;
    final baseIconHeight =
        (card.iconHeight != null &&
            card.iconHeight! >= 28 &&
            card.iconHeight! <= 64)
        ? card.iconHeight!.toDouble()
        : 40.0;
    final fitted = widget.cellWidth > 0
        ? math.max(20.0, (widget.cellWidth * 0.44).roundToDouble())
        : baseIconHeight;
    final iconHeight = math.min(baseIconHeight, fitted);

    String displayName = '';
    final title = (card.title ?? '').trim();
    if (title.isNotEmpty) {
      displayName = title;
    } else if (entity != null) {
      displayName = resolveEntityName(
        entity,
        row: cardRow,
        entityOverride: entityOv,
      );
    } else if (!state.entitiesLive) {
      // 首屏实时快照未到且无缓存元数据：先占位，不把实体 ID 当名称显示。
      displayName = '…';
    } else {
      displayName = entityId;
    }

    String icon = normalizeIconRef(card.icon) ?? '';
    if (icon.isEmpty) {
      icon = entity != null
          ? resolveEntityIcon(entity, row: cardRow, entityOverride: entityOv)
          : 'mdi:home';
    }

    final unavailable = entity == null || isEntityUnavailable(entity);
    final active =
        entity != null &&
        !pending &&
        (entity.state == 'on' ||
            entity.state == 'open' ||
            entity.state == 'locked' ||
            entity.state == 'home' ||
            entity.state == 'detected');
    final action = entity != null
        ? getIconWallAction(entity, state.status.toggleDomains)
        : null;
    final clickable =
        entity != null &&
        !pending &&
        !unavailable &&
        action != null &&
        !widget.editing;
    final stateText = entity != null
        ? formatStateText(entity, s)
        : (pending ? s.t('haos.state.pending') : s.t('haos.state.unavailable'));

    String? hint;
    if (pending) {
      hint = s.t('haos.control.pending');
    } else if (!state.status.connected) {
      hint = s.t('haos.control.notConnected');
    } else if (entity != null && isEntityUnavailable(entity)) {
      hint = s.t('haos.control.entityUnavailable');
    } else if (entity != null && action == null) {
      hint = s.t('haos.control.noAction');
    }

    final accent = haosCardAccent(card.color) ?? haosCardColorTokens['amber']!;
    final neutral = card.color == 'none';
    // 开启态样式对齐效果图：accent 实底整卡填充，图标与文字用 onAccent（白），
    // 与实体开关语义一致——「亮了就是亮了」；关闭态保持白底黑字。
    final onAccent = active && !neutral;
    final textColor = onAccent
        ? colors.onAccent
        : (neutral ? colors.muted : colors.ink);
    final bg = active ? (neutral ? colors.raised : accent) : colors.raised;
    final pressedBg = onAccent
        ? Color.alphaBlend(Colors.black.withValues(alpha: 0.12), accent)
        : Color.alphaBlend(accent.withValues(alpha: 0.26), colors.raised);
    final borderColor = onAccent ? accent : colors.divider;

    final nameText = Text(
      displayName,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: context.musicFlowTypography.metadata.copyWith(
        color: textColor,
        fontWeight: FontWeight.w600,
        fontSize: 13,
        height: 1.3,
      ),
    );

    final content = Container(
      width: double.infinity,
      height: widget.cellHeight,
      constraints: BoxConstraints(
        minHeight:
            widget.cellHeight ?? (widget.cellWidth > 0 ? widget.cellWidth : 88),
      ),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: _pressed ? pressedBg : bg,
        borderRadius: context.musicFlowRadii.surface,
        border: Border.all(color: borderColor),
      ),
      child: Opacity(
        opacity: unavailable ? 0.55 : 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (showIcon)
              HaosIcon(
                icon,
                size: iconHeight,
                color: onAccent
                    ? colors.onAccent
                    : (active ? colors.ink : textColor),
              ),
            if (showIcon && (showName || showState)) const SizedBox(height: 6),
            if (showName)
              widget.cellHeight != null ? Flexible(child: nameText) : nameText,
            if (showState) ...<Widget>[
              const SizedBox(height: 2),
              Text(
                stateText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: context.musicFlowTypography.metadata.copyWith(
                  color: active && !neutral ? textColor : colors.muted,
                  fontSize: 11,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    Widget child = content;
    if (clickable || widget.editing) {
      child = MusicFlowPressable(
        onPressed: widget.editing || !clickable
            ? null
            : () => _onTap(entity, action),
        borderRadius: context.musicFlowRadii.surface,
        minimumSize: const Size(0, 0),
        semanticLabel: displayName,
        child: content,
      );
    }
    if (hint != null) {
      child = Tooltip(message: hint, child: child);
    }
    if (widget.preview) {
      child = AbsorbPointer(child: child);
    }
    // 添加好的按钮卡片（tile/button）悬停浮起：与侧边栏/歌单卡片共用同一套
    // 浮起规格（上浮 5px + 圆角外侧立体阴影）。编辑态不浮起，避免拖拽定位时抖动。
    if (!widget.editing) {
      child = HaosEntryHoverFloat(
        borderRadius: context.musicFlowRadii.surface,
        child: child,
      );
    }
    return child;
  }

  Future<void> _onTap(HaEntity? entity, String? action) async {
    if (entity == null || action == null || _pressed) return;
    final err = await ref
        .read(haosControllerProvider.notifier)
        .runAction(
          entity.entityId,
          action,
          null,
          widget.strings.t('haos.control.actionFailed'),
        );
    if (!mounted) return;
    if (err != null) {
      haosToast(context, err, error: true);
      return;
    }
    setState(() => _pressed = true);
    _pressedTimer?.cancel();
    _pressedTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _pressed = false);
    });
  }
}

/// 标题卡片（heading）：镜像 CardHeading.vue。
class CardHeading extends StatelessWidget {
  const CardHeading({super.key, required this.card, required this.strings});

  final HaosCard card;
  final HaosStrings strings;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        children: <Widget>[
          if ((card.icon ?? '').isNotEmpty) ...<Widget>[
            HaosIcon(card.icon!, size: 22, color: colors.muted),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              (card.title ?? '').trim().isNotEmpty
                  ? card.title!.trim()
                  : strings.t('haos.cards.heading'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.musicFlowTypography.title.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 实体列表卡片（entities）：镜像 CardEntities.vue。
class CardEntities extends ConsumerWidget {
  const CardEntities({super.key, required this.card, required this.strings});

  final HaosCard card;
  final HaosStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(haosControllerProvider);
    final colors = context.musicFlowColors;
    final ids = card.entities ?? const <String>[];
    final rows = <Widget>[];
    for (var i = 0; i < ids.length; i++) {
      final id = ids[i];
      final entity = state.entities[id];
      final entityOv = state.dashboard.entityOverrides[id];
      final cardRow = card.rows?[id];
      if (i > 0) {
        rows.add(Divider(height: 1, color: colors.divider));
      }
      // 该实体既无实时快照也无缓存元数据：快照未到前显示占位（不用实体 ID
      // 充当名称）；快照已到仍缺失则按原样显示实体 ID + 不可用。
      final missingPending = !state.entitiesLive;
      if (entity == null) {
        rows.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            child: Row(
              children: <Widget>[
                HaosIcon('mdi:home', size: 22, color: colors.muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        missingPending ? '…' : id,
                        style: context.musicFlowTypography.label.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        strings.t(
                          missingPending
                              ? 'haos.state.pending'
                              : 'haos.state.unavailable',
                        ),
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
        );
        continue;
      }
      // 缓存占位实体（state 空串）：状态未刷新 → 显示名称/图标占位，不渲染
      // 控制控件（防止用旧状态误判而误点开关）。
      final pending = entity.state.isEmpty;
      final name = resolveEntityName(
        entity,
        row: cardRow,
        entityOverride: entityOv,
      );
      final icon = resolveEntityIcon(
        entity,
        row: cardRow,
        entityOverride: entityOv,
      );
      final mediaTitle = entity.domain == 'media_player'
          ? formatMediaTitle(entity)
          : '';
      final tone = stateTone(entity);
      final toneColor = switch (tone) {
        'on' => colors.accent,
        'unavailable' => colors.muted,
        _ => colors.ink,
      };
      rows.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colors.raised,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: HaosIcon(icon, size: 20, color: colors.muted),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.musicFlowTypography.label.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            formatStateText(entity, strings),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.musicFlowTypography.metadata
                                .copyWith(color: toneColor, fontSize: 12),
                          ),
                        ),
                        if (mediaTitle.isNotEmpty)
                          Expanded(
                            child: Text(
                              ' · $mediaTitle',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.musicFlowTypography.metadata
                                  .copyWith(color: colors.muted, fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                    if (!pending) ...<Widget>[
                      const SizedBox(height: 6),
                      EntityControl(entity: entity, strings: strings),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final title = (card.title ?? '').trim();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: haosPanelDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6, left: 2),
              child: Text(
                title,
                style: context.musicFlowTypography.metadata.copyWith(
                  color: colors.muted,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                strings.t('haos.picker.empty'),
                style: context.musicFlowTypography.metadata.copyWith(
                  color: colors.muted,
                ),
              ),
            )
          else
            ...rows,
        ],
      ),
    );
  }
}

/// 网格卡片（grid）：内部只放 1×1 小按钮（tile/button）。
class GridCard extends ConsumerWidget {
  const GridCard({
    super.key,
    required this.card,
    required this.strings,
    this.blockWidth = 0,
    this.editing = false,
    this.preview = false,
  });

  final HaosCard card;
  final HaosStrings strings;
  final double blockWidth;
  final bool editing;
  final bool preview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.musicFlowColors;
    final haosState = ref.watch(haosControllerProvider);
    final children = (card.cards ?? const <HaosCard>[])
        .where((c) => c.type == 'tile' || c.type == 'button')
        .toList();
    final columns = resolveGridCardColumns(card.columns);
    final square = card.square != false;
    final textScaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = blockWidth > 0
            ? blockWidth
            : (constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : iconWallMaxWidth);
        final cellW = gridCardCellWidth(width, columns);
        // 格高自适应：在基准（square 取格宽/96、非 square 96）之上，叠加子
        // 卡片文字内容需求高度（两行名称 + 状态行 + 字体缩放），避免窄格裁字。
        var contentHeight = 0.0;
        for (final child in children) {
          final entityId = (child.entities ?? const <String>[]).isNotEmpty
              ? child.entities!.first
              : '';
          final entity = entityId.isEmpty ? null : haosState.entities[entityId];
          final override = entityId.isEmpty
              ? null
              : haosState.dashboard.entityOverrides[entityId];
          contentHeight = math.max(
            contentHeight,
            estimateTileCellHeight(
              child,
              cellWidth: cellW,
              entity: entity,
              entityOverride: override,
              textScaler: textScaler,
            ),
          );
        }
        final baseHeight = square ? math.max(cellW, 96.0) : 96.0;
        final cellH = math.max(baseHeight, contentHeight);
        if (children.isEmpty) {
          return Container(
            width: double.infinity,
            height: 96,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.raised,
              borderRadius: context.musicFlowRadii.surface,
              border: Border.all(color: colors.divider),
            ),
            child: Text(
              strings.t('haos.wall.gridEmpty'),
              style: context.musicFlowTypography.metadata.copyWith(
                color: colors.muted,
              ),
            ),
          );
        }
        return Wrap(
          spacing: iconWallGap,
          runSpacing: iconWallGap,
          children: <Widget>[
            for (final child in children)
              SizedBox(
                width: cellW,
                height: cellH,
                child: IconWallCell(
                  card: child,
                  strings: strings,
                  cellWidth: cellW,
                  cellHeight: cellH,
                  editing: editing,
                  preview: preview,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 卡片宿主：按卡片类型分发（镜像 CardHost.vue）。
class CardHost extends StatelessWidget {
  const CardHost({
    super.key,
    required this.card,
    required this.strings,
    this.blockWidth = 0,
    this.cellWidth = 0,
    this.editing = false,
    this.preview = false,
    this.zoomable = true,
  });

  final HaosCard card;
  final HaosStrings strings;
  final double blockWidth;
  final double cellWidth;
  final bool editing;
  final bool preview;
  final bool zoomable;

  @override
  Widget build(BuildContext context) {
    if (card.type == 'grid') {
      return GridCard(
        card: card,
        strings: strings,
        blockWidth: blockWidth,
        editing: editing,
        preview: preview,
      );
    }
    if (card.type == 'tile' || card.type == 'button') {
      return IconWallCell(
        card: card,
        strings: strings,
        cellWidth: cellWidth,
        editing: editing,
        preview: preview,
      );
    }
    if (card.type == 'heading') {
      return CardHeading(card: card, strings: strings);
    }
    if (card.type == 'entities') {
      return AbsorbPointer(
        absorbing: editing || preview,
        child: CardEntities(card: card, strings: strings),
      );
    }
    if (card.type == 'camera') {
      return CardCamera(
        card: card,
        strings: strings,
        editing: editing,
        preview: preview,
        zoomable: zoomable,
      );
    }
    return const SizedBox.shrink();
  }
}
