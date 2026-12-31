import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/haos_strings.dart';
import '../logic/icon_wall.dart';
import '../models/haos_models.dart';
import '../state/haos_controller.dart';
import 'haos_cards.dart';
import 'haos_icon.dart';

typedef HaosSectionCommand = void Function(String command, HaosSection section);

/// 图标墙（分区并排 + 分区内卡片网格）：镜像 Web 端 IconWall.vue。
///
/// 布局对齐 HA sections 视图：
/// * 每行最多 4 个分区、分区间距 32（≤600 窄屏 8）、行间距 24；
/// * 整组宽度上限 = perRow * 500 + gap * (perRow - 1)，居中；
/// * 分区内网格列数由 [resolveIconWallSectionsLayout] 推导（自动 320px 最小列宽或手动列数）；
/// * 卡片占格：tile/button 1×1；camera 2×2（不足 2 列占整行）；heading/entities/grid 整行。
///
/// 编辑态（[editing]）：卡片内容不响应交互，浮层提供编辑/更多菜单（编辑、复制、
/// 左移、右移、移动到视图、删除），可长按拖拽卡片重排/跨分区移动；每个分区末尾有
/// 「添加卡片」与分区菜单编辑条。非编辑/预览态隐藏空分区。
class IconWall extends StatelessWidget {
  const IconWall({
    super.key,
    required this.view,
    required this.strings,
    this.editing = false,
    this.preview = false,
    this.onEditCard,
    this.onDeleteCard,
    this.onDuplicateCard,
    this.onMoveToView,
    this.onAddCard,
    this.onSectionCommand,
    this.onReorder,
  });

  final HaosView view;
  final HaosStrings strings;
  final bool editing;
  final bool preview;
  final ValueChanged<HaosCard>? onEditCard;
  final ValueChanged<HaosCard>? onDeleteCard;
  final ValueChanged<HaosCard>? onDuplicateCard;
  final ValueChanged<HaosCard>? onMoveToView;
  final ValueChanged<String>? onAddCard;
  final HaosSectionCommand? onSectionCommand;
  final ValueChanged<List<HaosSection>>? onReorder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 1200.0;
        final sections = view.sections;
        final rendered = (editing || preview)
            ? sections
            : sections.where((s) => s.cards.isNotEmpty).toList();
        final layout = resolveIconWallSectionsLayout(
          width,
          rendered.length,
          view.columns,
        );
        final showEditor = editing && !preview;

        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: layout.wrapperWidth,
            child: Wrap(
              spacing: layout.gap,
              runSpacing: iconWallSectionRowGap,
              alignment: WrapAlignment.start,
              crossAxisAlignment: WrapCrossAlignment.start,
              children: <Widget>[
                for (var i = 0; i < rendered.length; i++)
                  SizedBox(
                    width: layout.blockWidth,
                    child: _SectionBlock(
                      key: ValueKey<String>('haos-section-${rendered[i].id}'),
                      view: view,
                      section: rendered[i],
                      sectionIndex: i,
                      sectionCount: sections.length,
                      strings: strings,
                      layout: layout,
                      editing: editing,
                      preview: preview,
                      showEditor: showEditor,
                      onEditCard: onEditCard,
                      onDeleteCard: onDeleteCard,
                      onDuplicateCard: onDuplicateCard,
                      onMoveToView: onMoveToView,
                      onAddCard: onAddCard,
                      onSectionCommand: onSectionCommand,
                      onReorder: onReorder,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SectionBlock extends ConsumerWidget {
  const _SectionBlock({
    super.key,
    required this.view,
    required this.section,
    required this.sectionIndex,
    required this.sectionCount,
    required this.strings,
    required this.layout,
    required this.editing,
    required this.preview,
    required this.showEditor,
    this.onEditCard,
    this.onDeleteCard,
    this.onDuplicateCard,
    this.onMoveToView,
    this.onAddCard,
    this.onSectionCommand,
    this.onReorder,
  });

  final HaosView view;
  final HaosSection section;
  final int sectionIndex;
  final int sectionCount;
  final HaosStrings strings;
  final IconWallSectionsLayout layout;
  final bool editing;
  final bool preview;
  final bool showEditor;
  final ValueChanged<HaosCard>? onEditCard;
  final ValueChanged<HaosCard>? onDeleteCard;
  final ValueChanged<HaosCard>? onDuplicateCard;
  final ValueChanged<HaosCard>? onMoveToView;
  final ValueChanged<String>? onAddCard;
  final HaosSectionCommand? onSectionCommand;
  final ValueChanged<List<HaosSection>>? onReorder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final columns = layout.columns;
    final cellWidth = layout.cellWidth;
    // 行高自适应：除基准（格宽/96 下限）外，再对分区内 1×1 卡片的实际文字
    // 内容估算需求高度（两行名称 + 状态行 + 字体缩放），窄屏小格下不再把
    // 「长实体名 + 状态文本」裁剪掉。安卓与 Windows 共用本 widget，天然一致。
    final haosState = ref.watch(haosControllerProvider);
    var contentHeight = 0.0;
    final textScaler = MediaQuery.textScalerOf(context);
    for (final card in section.cards) {
      if (card.type != 'tile' && card.type != 'button') continue;
      final entityId = (card.entities ?? const <String>[]).isNotEmpty
          ? card.entities!.first
          : '';
      final entity = entityId.isEmpty ? null : haosState.entities[entityId];
      final override = entityId.isEmpty
          ? null
          : haosState.dashboard.entityOverrides[entityId];
      contentHeight = math.max(
        contentHeight,
        estimateTileCellHeight(
          card,
          cellWidth: cellWidth,
          entity: entity,
          entityOverride: override,
          textScaler: textScaler,
        ),
      );
    }
    final rowHeight = math.max(math.max(cellWidth, 96.0), contentHeight);

    // 把分区卡片按「整行卡片」切段：整行卡片（heading/entities/grid）自然流布局，
    // 其余（1×1 tile/button 与 2×2 camera）走固定格宽/格高的占格网格。
    final blocks = <Widget>[];
    final batch = <HaosCard>[];
    var batchStartIndex = 0;

    void flushBatch() {
      if (batch.isEmpty) return;
      blocks.add(
        _SpanGrid(
          key: ValueKey<String>(
            'haos-batch-${section.id}-$batchStartIndex',
          ),
          view: view,
          section: section,
          cards: List<HaosCard>.of(batch),
          columns: columns,
          cellWidth: cellWidth,
          rowHeight: rowHeight,
          strings: strings,
          editing: editing,
          preview: preview,
          showEditor: showEditor,
          sectionId: section.id,
          startIndex: batchStartIndex,
          onEditCard: onEditCard,
          onDeleteCard: onDeleteCard,
          onDuplicateCard: onDuplicateCard,
          onMoveToView: onMoveToView,
          onReorder: onReorder,
        ),
      );
      batch.clear();
    }

    for (var i = 0; i < section.cards.length; i++) {
      final card = section.cards[i];
      final span = iconWallSpan(card, columns);
      if (span.fullRow) {
        flushBatch();
        batchStartIndex = i + 1;
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(bottom: iconWallGap),
            child: _CardItem(
              key: ValueKey<String>('haos-card-${section.id}-${card.id}'),
              view: view,
              section: section,
              card: card,
              index: i,
              strings: strings,
              blockWidth: layout.blockWidth,
              cellWidth: cellWidth,
              editing: editing,
              preview: preview,
              showEditor: showEditor,
              fullRow: true,
              onEditCard: onEditCard,
              onDeleteCard: onDeleteCard,
              onDuplicateCard: onDuplicateCard,
              onMoveToView: onMoveToView,
              onReorder: onReorder,
            ),
          ),
        );
      } else {
        if (batch.isEmpty) batchStartIndex = i;
        batch.add(card);
      }
    }
    flushBatch();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ...blocks,
        if (showEditor)
          _SectionBar(
            strings: strings,
            section: section,
            sectionIndex: sectionIndex,
            sectionCount: sectionCount,
            canMoveLeft: sectionIndex > 0,
            canMoveRight: sectionIndex < sectionCount - 1,
            onAddCard: onAddCard,
            onSectionCommand: onSectionCommand,
          ),
      ],
    );
  }
}

class _Placement {
  const _Placement({
    required this.card,
    required this.index,
    required this.col,
    required this.row,
    required this.colSpan,
    required this.rowSpan,
  });

  final HaosCard card;
  final int index;
  final int col;
  final int row;
  final int colSpan;
  final int rowSpan;
}

/// 占格网格批处理：按源顺序 first-fit 放置 1×1 / 2×2 卡片（固定格宽、格高）。
class _SpanGrid extends StatelessWidget {
  const _SpanGrid({
    super.key,
    required this.view,
    required this.section,
    required this.cards,
    required this.columns,
    required this.cellWidth,
    required this.rowHeight,
    required this.strings,
    required this.editing,
    required this.preview,
    required this.showEditor,
    required this.sectionId,
    required this.startIndex,
    this.onEditCard,
    this.onDeleteCard,
    this.onDuplicateCard,
    this.onMoveToView,
    this.onReorder,
  });

  final HaosView view;
  final HaosSection section;
  final List<HaosCard> cards;
  final int columns;
  final double cellWidth;
  final double rowHeight;
  final HaosStrings strings;
  final bool editing;
  final bool preview;
  final bool showEditor;
  final String sectionId;
  final int startIndex;
  final ValueChanged<HaosCard>? onEditCard;
  final ValueChanged<HaosCard>? onDeleteCard;
  final ValueChanged<HaosCard>? onDuplicateCard;
  final ValueChanged<HaosCard>? onMoveToView;
  final ValueChanged<List<HaosSection>>? onReorder;

  @override
  Widget build(BuildContext context) {
    final cols = math.max(1, columns);
    final occupancy = <List<bool>>[];
    void ensureRow(int r) {
      while (occupancy.length <= r) {
        occupancy.add(List<bool>.filled(cols, false));
      }
    }

    bool fits(int r, int c, int cs, int rs) {
      if (c + cs > cols) return false;
      for (var dr = 0; dr < rs; dr++) {
        ensureRow(r + dr);
        for (var dc = 0; dc < cs; dc++) {
          if (occupancy[r + dr][c + dc]) return false;
        }
      }
      return true;
    }

    final placements = <_Placement>[];
    var scanRow = 0;
    var scanCol = 0;
    var maxRow = 0;
    for (var i = 0; i < cards.length; i++) {
      final card = cards[i];
      final span = iconWallSpan(card, cols);
      final cs = math.min(span.colSpan, cols);
      final rs = math.max(1, span.rowSpan);
      var placed = false;
      var r = scanRow;
      var c = scanCol;
      while (!placed) {
        if (c + cs > cols) {
          r += 1;
          c = 0;
          continue;
        }
        if (fits(r, c, cs, rs)) {
          for (var dr = 0; dr < rs; dr++) {
            ensureRow(r + dr);
            for (var dc = 0; dc < cs; dc++) {
              occupancy[r + dr][c + dc] = true;
            }
          }
          placements.add(
            _Placement(
              card: card,
              index: startIndex + i,
              col: c,
              row: r,
              colSpan: cs,
              rowSpan: rs,
            ),
          );
          maxRow = math.max(maxRow, r + rs);
          c += cs;
          if (c >= cols) {
            r += 1;
            c = 0;
          }
          scanRow = r;
          scanCol = c;
          placed = true;
        } else {
          c += 1;
        }
      }
    }

    final totalRows = math.max(1, maxRow);
    final totalWidth = cols * cellWidth + (cols - 1) * iconWallGap;
    final totalHeight = totalRows * rowHeight + (totalRows - 1) * iconWallGap;

    return SizedBox(
      width: totalWidth,
      height: totalHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          for (final p in placements)
            Positioned(
              left: p.col * (cellWidth + iconWallGap),
              top: p.row * (rowHeight + iconWallGap),
              width: p.colSpan * cellWidth + (p.colSpan - 1) * iconWallGap,
              height: p.rowSpan * rowHeight + (p.rowSpan - 1) * iconWallGap,
              child: _CardItem(
                key: ValueKey<String>('haos-card-$sectionId-${p.card.id}'),
                view: view,
                section: section,
                card: p.card,
                index: p.index,
                strings: strings,
                blockWidth: totalWidth,
                cellWidth: cellWidth,
                editing: editing,
                preview: preview,
                showEditor: showEditor,
                fullRow: false,
                cellHeight: rowHeight,
                dragSectionId: sectionId,
                onEditCard: onEditCard,
                onDeleteCard: onDeleteCard,
                onDuplicateCard: onDuplicateCard,
                onMoveToView: onMoveToView,
                onReorder: onReorder,
              ),
            ),
        ],
      ),
    );
  }

}

class _DragData {
  const _DragData(this.sectionId, this.cardId, this.index);

  final String sectionId;
  final String cardId;
  final int index;
}

class _CardItem extends StatelessWidget {
  const _CardItem({
    super.key,
    required this.view,
    required this.section,
    required this.card,
    required this.index,
    required this.strings,
    required this.blockWidth,
    required this.cellWidth,
    required this.editing,
    required this.preview,
    required this.showEditor,
    required this.fullRow,
    this.cellHeight,
    this.dragSectionId,
    this.onEditCard,
    this.onDeleteCard,
    this.onDuplicateCard,
    this.onMoveToView,
    this.onReorder,
  });

  final HaosView? view;
  final HaosSection? section;
  final HaosCard card;
  final int index;
  final HaosStrings strings;
  final double blockWidth;
  final double cellWidth;
  final bool editing;
  final bool preview;
  final bool showEditor;
  final bool fullRow;
  final double? cellHeight;
  final String? dragSectionId;
  final ValueChanged<HaosCard>? onEditCard;
  final ValueChanged<HaosCard>? onDeleteCard;
  final ValueChanged<HaosCard>? onDuplicateCard;
  final ValueChanged<HaosCard>? onMoveToView;
  final ValueChanged<List<HaosSection>>? onReorder;

  String get _sectionId => dragSectionId ?? section?.id ?? '';

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final cardWidget = card.type == 'grid'
        ? GridCard(
            card: card,
            strings: strings,
            blockWidth: blockWidth,
            editing: editing,
            preview: preview,
          )
        : (card.type == 'tile' || card.type == 'button')
        ? IconWallCell(
            card: card,
            strings: strings,
            cellWidth: cellWidth,
            cellHeight: cellHeight,
            editing: editing,
            preview: preview,
          )
        : CardHost(
            card: card,
            strings: strings,
            blockWidth: blockWidth,
            cellWidth: cellWidth,
            editing: editing,
            preview: preview,
            zoomable: !editing,
          );

    Widget body = cardWidget;
    if (showEditor) {
      // 编辑态卡片内容 inert，由外层浮层承载交互/拖拽。
      body = AbsorbPointer(child: body);
      body = Stack(
        fit: fullRow ? StackFit.loose : StackFit.expand,
        children: <Widget>[
          body,
          Positioned.fill(
            child: _EditorOverlay(
              card: card,
              strings: strings,
              index: index,
              cardCount: section?.cards.length ?? 0,
              onEdit: onEditCard,
              onDelete: onDeleteCard,
              onDuplicate: onDuplicateCard,
              onMoveToView: onMoveToView,
              onMoveLeft: () {
                final sec = section;
                if (sec == null || view == null || index <= 0) return;
                onReorder?.call(
                  reorderSectionCards(view!.sections, sec.id, index, index - 1),
                );
              },
              onMoveRight: () {
                final sec = section;
                if (sec == null || view == null) return;
                if (index >= sec.cards.length - 1) return;
                onReorder?.call(
                  reorderSectionCards(view!.sections, sec.id, index, index + 1),
                );
              },
            ),
          ),
        ],
      );
    }

    if (showEditor && _sectionId.isNotEmpty) {
      // 长按拖拽：拖到本分区或其它分区的卡片上完成重排/跨分区移动。
      // 注意：builder 闭包必须捕获「套拖拽前的本体」快照，不能直接引用 body
      // ——下面会把 body 重新赋值为 DragTarget 本身，若闭包内用 body 作为 child
      // 会形成 DragTarget→Draggable→DragTarget 的无限自嵌套（编辑态构建卡死）。
      final dragData = _DragData(_sectionId, card.id, index);
      final Widget dragChild = body;
      body = DragTarget<_DragData>(
        onWillAcceptWithDetails: (details) {
          final from = details.data;
          return from.cardId != card.id;
        },
        onAcceptWithDetails: (details) {
          final from = details.data;
          final v = view;
          if (v == null) return;
          onReorder?.call(
            moveCardToSection(
              v.sections,
              from.cardId,
              from.sectionId,
              _sectionId,
              index,
            ),
          );
        },
        builder: (context, candidates, rejected) {
          final hovering = candidates.isNotEmpty;
          final content = LongPressDraggable<_DragData>(
            data: dragData,
            delay: const Duration(milliseconds: 280),
            feedback: Material(
              color: Colors.transparent,
              child: Opacity(
                opacity: 0.75,
                child: SizedBox(
                  width: fullRow ? blockWidth : cellWidth,
                  height: 88,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.raised,
                        borderRadius: context.musicFlowRadii.surface,
                        border: Border.all(color: colors.accent),
                      ),
                      child: Center(
                        child: HaosIcon('mdi:drag', size: 22, color: colors.accent),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            childWhenDragging: Opacity(opacity: 0.55, child: dragChild),
            child: dragChild,
          );
          if (!hovering) return content;
          return DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: context.musicFlowRadii.surface,
              border: Border.all(color: colors.accent, width: 2),
            ),
            child: content,
          );
        },
      );
    }

    return body;
  }
}

class _EditorOverlay extends StatelessWidget {
  const _EditorOverlay({
    required this.card,
    required this.strings,
    required this.index,
    required this.cardCount,
    this.onEdit,
    this.onDelete,
    this.onDuplicate,
    this.onMoveToView,
    this.onMoveLeft,
    this.onMoveRight,
  });

  final HaosCard card;
  final HaosStrings strings;
  final int index;
  final int cardCount;
  final ValueChanged<HaosCard>? onEdit;
  final ValueChanged<HaosCard>? onDelete;
  final ValueChanged<HaosCard>? onDuplicate;
  final ValueChanged<HaosCard>? onMoveToView;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;

  Future<void> _openMenu(BuildContext context) async {
    final colors = context.musicFlowColors;
    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final pos = box.localToGlobal(Offset.zero, ancestor: overlay);
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        pos.dx + box.size.width - 160,
        pos.dy + 28,
        math.max(0, overlay.size.width - pos.dx - box.size.width),
        0,
      ),
      color: colors.surface,
      items: <PopupMenuEntry<String>>[
        _menuItem('edit', strings.t('haos.editor.editCard')),
        _menuItem('duplicate', strings.t('haos.wall.duplicate')),
        _menuItem(
          'moveLeft',
          strings.t('haos.wall.moveLeft'),
          enabled: index > 0,
        ),
        _menuItem(
          'moveRight',
          strings.t('haos.wall.moveRight'),
          enabled: index < cardCount - 1,
        ),
        _menuItem('moveToView', strings.t('haos.wall.moveToView')),
        const PopupMenuDivider(),
        _menuItem(
          'delete',
          strings.t('haos.editor.deleteCard'),
          color: colors.error,
        ),
      ],
    );
    if (selected == null) return;
    switch (selected) {
      case 'edit':
        onEdit?.call(card);
      case 'duplicate':
        onDuplicate?.call(card);
      case 'moveLeft':
        onMoveLeft?.call();
      case 'moveRight':
        onMoveRight?.call();
      case 'moveToView':
        onMoveToView?.call(card);
      case 'delete':
        onDelete?.call(card);
    }
  }

  PopupMenuItem<String> _menuItem(
    String value,
    String label, {
    bool enabled = true,
    Color? color,
  }) {
    return PopupMenuItem<String>(
      value: value,
      enabled: enabled,
      height: 36,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          color: color,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.accent.withValues(alpha: 0.08),
        borderRadius: context.musicFlowRadii.surface,
        border: Border.all(
          color: colors.accent.withValues(alpha: 0.6),
          width: 1.2,
        ),
      ),
      child: Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _OverlayTool(
                icon: 'mdi:pencil',
                label: strings.t('haos.editor.editCard'),
                onTap: () => onEdit?.call(card),
              ),
              const SizedBox(width: 4),
              Builder(
                builder: (btnContext) => _OverlayTool(
                  icon: 'mdi:dots-horizontal',
                  label: strings.t('haos.wall.more'),
                  onTap: () => _openMenu(btnContext),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OverlayTool extends StatelessWidget {
  const _OverlayTool({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    return Tooltip(
      message: label,
      child: MusicFlowPressable(
        onPressed: onTap,
        borderRadius: BorderRadius.circular(999),
        minimumSize: const Size(26, 26),
        semanticLabel: label,
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.surface,
            shape: BoxShape.circle,
            border: Border.all(color: colors.controlBoundary),
          ),
          child: HaosIcon(icon, size: 14, color: colors.ink),
        ),
      ),
    );
  }
}

class _SectionBar extends StatelessWidget {
  const _SectionBar({
    required this.strings,
    required this.section,
    required this.sectionIndex,
    required this.sectionCount,
    required this.canMoveLeft,
    required this.canMoveRight,
    this.onAddCard,
    this.onSectionCommand,
  });

  final HaosStrings strings;
  final HaosSection section;
  final int sectionIndex;
  final int sectionCount;
  final bool canMoveLeft;
  final bool canMoveRight;
  final ValueChanged<String>? onAddCard;
  final HaosSectionCommand? onSectionCommand;

  Future<void> _openMenu(BuildContext context) async {
    final colors = context.musicFlowColors;
    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final pos = box.localToGlobal(Offset.zero, ancestor: overlay);
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        pos.dx + box.size.width - 190,
        pos.dy,
        math.max(0, overlay.size.width - pos.dx - box.size.width),
        0,
      ),
      color: colors.surface,
      items: <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'moveLeft',
          enabled: canMoveLeft,
          height: 36,
          child: Text(
            strings.t('haos.wall.moveSectionLeft'),
            style: const TextStyle(fontSize: 13),
          ),
        ),
        PopupMenuItem<String>(
          value: 'moveRight',
          enabled: canMoveRight,
          height: 36,
          child: Text(
            strings.t('haos.wall.moveSectionRight'),
            style: const TextStyle(fontSize: 13),
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'clear',
          enabled: section.cards.isNotEmpty,
          height: 36,
          child: Text(
            strings.t('haos.wall.clearSection'),
            style: const TextStyle(fontSize: 13),
          ),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          height: 36,
          child: Text(
            strings.t('haos.wall.deleteSection'),
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ],
    );
    if (selected == null) return;
    onSectionCommand?.call(selected, section);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    return Row(
      // 不能 stretch：分区编辑条位于纵向无界约束的 Column 中，stretch 会把
      // 无限高度传给子项（BoxConstraints forces an infinite height）。两侧
      // 子项都用 minHeight: 56 自行撑高即可对齐。
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: Tooltip(
            message: strings.t('haos.wall.addCardToSection'),
            child: MusicFlowPressable(
              onPressed: onAddCard == null
                  ? null
                  : () => onAddCard!(section.id),
              borderRadius: context.musicFlowRadii.surface,
              minimumSize: const Size(0, 56),
              semanticLabel: strings.t('haos.wall.addCardToSection'),
              child: Container(
                constraints: const BoxConstraints(minHeight: 56),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: context.musicFlowRadii.surface,
                  border: Border.all(
                    color: colors.accent.withValues(alpha: 0.85),
                    width: 2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    HaosIcon('mdi:plus', size: 18, color: colors.ink),
                    const SizedBox(width: 6),
                    Text(
                      strings.t('haos.toolbar.addCard'),
                      style: context.musicFlowTypography.label.copyWith(
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Builder(
          builder: (btnContext) => Tooltip(
            message: strings.t('haos.wall.sectionMenu'),
            child: MusicFlowPressable(
              onPressed: () => _openMenu(btnContext),
              borderRadius: context.musicFlowRadii.surface,
              minimumSize: const Size(46, 56),
              semanticLabel: strings.t('haos.wall.sectionMenu'),
              child: Container(
                width: 46,
                constraints: const BoxConstraints(minHeight: 56),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.raised,
                  borderRadius: context.musicFlowRadii.surface,
                  border: Border.all(
                    color: colors.controlBoundary,
                    width: 2,
                  ),
                ),
                child: HaosIcon(
                  'mdi:dots-horizontal',
                  size: 18,
                  color: colors.ink,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 供页面/测试复用的空状态图标名。
const String haosWallEmptyIcon = 'mdi:view-dashboard-outline';

/// 供页面空态使用的图标组件（保持依赖集中在本模块）。
class HaosWallEmptyIcon extends StatelessWidget {
  const HaosWallEmptyIcon({super.key, this.size = 42});

  final double size;

  @override
  Widget build(BuildContext context) {
    return HaosIcon(
      haosWallEmptyIcon,
      size: size,
      color: context.musicFlowColors.muted,
    );
  }
}
