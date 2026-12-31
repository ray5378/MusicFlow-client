// 图标墙布局引擎（纯函数，镜像 Web 端 iconWall.ts）：对齐 HA sections 视图网格规则。
import 'dart:math' as math;

import 'package:flutter/painting.dart' show TextScaler;

import '../models/haos_models.dart';
import 'entity_control.dart';
import 'icon_map.dart';

/// HA sections 视图原值：单列最小宽度 320px；列间距桌面 32px、≤600px 视口 8px。
const double iconWallColumnMinWidth = 320;
const double iconWallColumnGap = 32;
const double iconWallColumnGapNarrow = 8;
const double iconWallNarrowBreakpoint = 600;

/// 图标墙整块最大宽度（对应 HA sections 单列 section 上限 500px）。
const double iconWallMaxWidth = 500;

/// 图标墙格间距（grid section 内部默认 8px）。
const double iconWallGap = 8;
const int iconWallMinColumns = 1;
const int iconWallMaxColumns = 12;

/// 每行最多并排的分区列数（HA sections 视图 DEFAULT_MAX_COLUMNS = 4）。
const int iconWallMaxSectionColumns = 4;

/// 分区换行时的行间距（HA sections 视图 --row-gap 默认 24px）。
const double iconWallSectionRowGap = 24;

/// 网格卡片：columns 默认 3；square 默认 true。
const int gridCardDefaultColumns = 3;
const int gridCardMinColumns = 1;
const int gridCardMaxColumns = 12;

final math.Random _rand = math.Random();

/// 卡片/视图/分区 ID 生成。
String genHaosId(String prefix) {
  final ts = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
  final rand = _rand.nextInt(0x7fffffff).toRadixString(36).padLeft(4, '0');
  return '${prefix}_$ts${rand.substring(0, math.min(5, rand.length))}';
}

/// 估算文本在给定宽度内需要的行数（CJK 字符按 1em、拉丁/数字按 0.62em 估宽，
/// 名称在卡片内最多 2 行、状态行最多 1 行，超出由 ellipsis 截断）。
int _estimateTextLines(String text, double maxWidth, double fontSize) {
  if (text.isEmpty || maxWidth <= 0 || fontSize <= 0) return 1;
  var em = 0.0;
  for (final rune in text.runes) {
    em += rune >= 0x2E80 ? 1.0 : 0.62;
  }
  return ((em * fontSize) / maxWidth).ceil().clamp(1, 2);
}

/// 估算 1×1 tile/button 卡片内容所需的最小格高（含上下 padding），供行高
/// 自适应取 max（详见 IconWallCell 的实际排版：padding 8×2、图标区、图标-文字
/// 间距 6、名称最多 2 行 fontSize 13/1.3、状态 1 行 fontSize 11）。
/// [textScaler] 反映系统字体缩放；安卓与 Windows 共用同一逻辑，行为一致。
double estimateTileCellHeight(
  HaosCard card, {
  required double cellWidth,
  required HaEntity? entity,
  HaosOverride? entityOverride,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  if (card.type != 'tile' && card.type != 'button') return 0;
  final showIcon = card.showIcon != false;
  final showName = card.showName != false;
  final showState = card.showState == true;
  if (!showIcon && !showName && !showState) return 0;
  const padding = 16.0;
  final baseIconHeight =
      (card.iconHeight != null &&
          card.iconHeight! >= 28 &&
          card.iconHeight! <= 64)
      ? card.iconHeight!.toDouble()
      : 40.0;
  final fitted = cellWidth > 0
      ? math.max(20.0, (cellWidth * 0.44).roundToDouble())
      : baseIconHeight;
  final iconHeight = math.min(baseIconHeight, fitted);

  var h = padding;
  if (showIcon) h += iconHeight;
  if (showIcon && (showName || showState)) h += 6;
  if (showName) {
    final entityId = (card.entities ?? const <String>[]).isNotEmpty
        ? card.entities!.first
        : '';
    var name = (card.title ?? '').trim();
    if (name.isEmpty) {
      name = entity != null
          ? resolveEntityName(
              entity,
              row: card.rows?[entity.entityId],
              entityOverride: entityOverride,
            )
          : entityId;
    }
    final fontSize = textScaler.scale(13);
    final lines = _estimateTextLines(name, cellWidth - padding, fontSize);
    h += lines * fontSize * 1.3;
  }
  if (showState) {
    h += 2 + textScaler.scale(11) * 1.45;
  }
  return h;
}

/// 找到新视图 id（避免与现有重复）。
String nextViewId(List<HaosView> views) {
  final ids = views.map((v) => v.id).toSet();
  var id = genHaosId('v');
  while (ids.contains(id)) {
    id = genHaosId('v');
  }
  return id;
}

/// 新建一个匿名空分区。
HaosSection createSection() =>
    HaosSection(id: genHaosId('s'), cards: <HaosCard>[]);

/// 分区整体左移/右移，不改变分区内部顺序。
List<HaosSection> moveSection(
  List<HaosSection> sections,
  String sectionId,
  int dir,
) {
  final idx = sections.indexWhere((s) => s.id == sectionId);
  final target = idx + dir;
  if (idx < 0 || target < 0 || target >= sections.length) {
    return sections.map((s) => s.copy()).toList();
  }
  final next = sections.map((s) => s.copy()).toList();
  final tmp = next[idx];
  next[idx] = next[target];
  next[target] = tmp;
  return next;
}

List<HaosSection> deleteSection(List<HaosSection> sections, String sectionId) {
  return sections.where((s) => s.id != sectionId).map((s) => s.copy()).toList();
}

List<HaosSection> clearSection(List<HaosSection> sections, String sectionId) {
  return sections.map((s) {
    if (s.id == sectionId) return HaosSection(id: s.id, cards: <HaosCard>[]);
    return s.copy();
  }).toList();
}

List<HaosCard> reorderCards(List<HaosCard> cards, int fromIndex, int toIndex) {
  if (fromIndex < 0 ||
      fromIndex >= cards.length ||
      toIndex < 0 ||
      toIndex >= cards.length) {
    return cards.map((c) => c.copy()).toList();
  }
  final next = cards.map((c) => c.copy()).toList();
  final moved = next.removeAt(fromIndex);
  next.insert(toIndex, moved);
  return next;
}

List<HaosSection> reorderSectionCards(
  List<HaosSection> sections,
  String sectionId,
  int fromIndex,
  int toIndex,
) {
  return sections.map((s) {
    if (s.id == sectionId) {
      return HaosSection(
        id: s.id,
        cards: reorderCards(s.cards, fromIndex, toIndex),
      );
    }
    return s.copy();
  }).toList();
}

/// 跨分区移动卡片（同分区等价于按目标下标重排）。
List<HaosSection> moveCardToSection(
  List<HaosSection> sections,
  String cardId,
  String fromSectionId,
  String toSectionId,
  int toIndex,
) {
  final next = sections.map((s) => s.copy()).toList();
  final fromIdx = next.indexWhere((s) => s.id == fromSectionId);
  if (fromIdx < 0) return next;
  final from = next[fromIdx];
  final cardIndex = from.cards.indexWhere((c) => c.id == cardId);
  if (cardIndex < 0) return next;
  if (fromSectionId == toSectionId) {
    final clamped = math.min(math.max(toIndex, 0), from.cards.length - 1);
    return reorderSectionCards(next, fromSectionId, cardIndex, clamped);
  }
  final toIdx = next.indexWhere((s) => s.id == toSectionId);
  if (toIdx < 0) return next;
  final to = next[toIdx];
  final moved = from.cards.removeAt(cardIndex);
  final at = math.min(math.max(toIndex, 0), to.cards.length);
  to.cards.insert(at, moved);
  return next;
}

/// 深拷贝卡片并重新生成 id（grid 卡片递归重生成子卡片 id）。
HaosCard cloneCardWithNewIds(HaosCard card) {
  final copy = card.copy()..id = genHaosId('c');
  if (copy.type == 'grid' && copy.cards != null) {
    copy.cards = copy.cards!.map(cloneCardWithNewIds).toList();
  }
  return copy;
}

int _clampInt(int v, int min, int max) => v < min ? min : (v > max ? max : v);

/// 计算实际列数：手动 1-12 优先；自动按 HA 320px 最小列宽公式推导。
int resolveIconWallColumns(double containerWidth, [int? manualColumns]) {
  if (manualColumns != null) {
    return _clampInt(manualColumns, iconWallMinColumns, iconWallMaxColumns);
  }
  final gap = containerWidth <= iconWallNarrowBreakpoint
      ? iconWallColumnGapNarrow
      : iconWallColumnGap;
  final cols = ((containerWidth - gap) / (iconWallColumnMinWidth + gap))
      .floor();
  return _clampInt(cols, iconWallMinColumns, iconWallMaxColumns);
}

double iconWallLayoutWidth(double containerWidth) {
  return math.max(0, math.min(containerWidth, iconWallMaxWidth));
}

double iconWallCellWidth(double containerWidth, int columns) {
  final cols = _clampInt(columns, iconWallMinColumns, iconWallMaxColumns);
  final content =
      iconWallLayoutWidth(containerWidth) - iconWallGap * (cols - 1);
  return math.max(0, content / cols);
}

int resolveGridCardColumns([int? columns]) {
  if (columns != null) {
    return _clampInt(columns, gridCardMinColumns, gridCardMaxColumns);
  }
  return gridCardDefaultColumns;
}

double gridCardCellWidth(double blockWidth, [int? columns]) {
  final cols = resolveGridCardColumns(columns);
  final content = math.max(0.0, blockWidth) - iconWallGap * (cols - 1);
  return math.max(0, content / cols);
}

class IconWallSectionsLayout {
  const IconWallSectionsLayout({
    required this.perRow,
    required this.gap,
    required this.wrapperWidth,
    required this.blockWidth,
    required this.columns,
    required this.cellWidth,
  });

  final int perRow;
  final double gap;
  final double wrapperWidth;
  final double blockWidth;
  final int columns;
  final double cellWidth;
}

IconWallSectionsLayout resolveIconWallSectionsLayout(
  double containerWidth,
  int sectionCount, [
  int? manualColumns,
]) {
  final count = math.max(1, sectionCount);
  final gap = containerWidth <= iconWallNarrowBreakpoint
      ? iconWallColumnGapNarrow
      : iconWallColumnGap;
  final measured = ((containerWidth - gap) / (iconWallColumnMinWidth + gap))
      .floor();
  final perRow = math.min(
    count,
    math.min(iconWallMaxSectionColumns, math.max(1, measured)),
  );
  final maxWidth = perRow * iconWallMaxWidth + (perRow - 1) * gap;
  final wrapperWidth = math.max(0.0, math.min(containerWidth, maxWidth));
  final blockWidth = math.max(
    0.0,
    (wrapperWidth - (perRow - 1) * gap) / perRow,
  );
  final columns = resolveIconWallColumns(containerWidth, manualColumns);
  final cellWidth = math.max(
    0.0,
    (blockWidth - iconWallGap * (columns - 1)) / columns,
  );
  return IconWallSectionsLayout(
    perRow: perRow,
    gap: gap,
    wrapperWidth: wrapperWidth,
    blockWidth: blockWidth,
    columns: columns,
    cellWidth: cellWidth,
  );
}

class IconWallSpan {
  const IconWallSpan({
    required this.colSpan,
    required this.rowSpan,
    required this.fullRow,
  });

  final int colSpan;
  final int rowSpan;
  final bool fullRow;
}

/// 占格规则：单实体卡 1 格；heading/entities/grid 整行；camera 2×2（不足 2 列占整行）。
IconWallSpan iconWallSpan(HaosCard card, int columns) {
  final cols = _clampInt(columns, iconWallMinColumns, iconWallMaxColumns);
  if (card.type == 'heading' ||
      card.type == 'entities' ||
      card.type == 'grid') {
    return IconWallSpan(colSpan: cols, rowSpan: 1, fullRow: true);
  }
  if (card.type == 'camera') {
    if (cols < 2) {
      return IconWallSpan(colSpan: cols, rowSpan: 2, fullRow: true);
    }
    return const IconWallSpan(colSpan: 2, rowSpan: 2, fullRow: false);
  }
  return const IconWallSpan(colSpan: 1, rowSpan: 1, fullRow: false);
}

/// 从当前可用实体生成示例布局：一个匿名分区 + 一张网格卡片（最多 12 个 tile 子按钮）。
HaosView buildSampleIconWallView(
  List<HaEntity> entities,
  List<String> toggleDomains, {
  String title = 'Home',
}) {
  const priority = <String>[
    'light',
    'switch',
    'input_boolean',
    'fan',
    'scene',
    'cover',
    'climate',
    'media_player',
    'button',
    'input_button',
    'script',
  ];
  final usable = entities
      .where(
        (e) =>
            !e.hidden &&
            !e.disabled &&
            e.state != 'unavailable' &&
            getIconWallAction(e, toggleDomains) != null,
      )
      .toList();
  usable.sort((a, b) {
    final pa = priority.indexOf(a.domain);
    final pb = priority.indexOf(b.domain);
    final x = (pa < 0 ? 99 : pa).compareTo(pb < 0 ? 99 : pb);
    return x != 0 ? x : a.name.compareTo(b.name);
  });
  final picked = usable.take(12).toList();
  final children = picked.map((e) {
    return HaosCard(
      id: 'c_${e.entityId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}',
      type: 'tile',
    )..entities = <String>[e.entityId];
  }).toList();
  final gridCard = HaosCard(id: genHaosId('c'), type: 'grid')
    ..columns = gridCardDefaultColumns
    ..square = true
    ..cards = children;
  return HaosView(
    id: genHaosId('v'),
    title: title,
    columns: null,
    sections: <HaosSection>[
      HaosSection(id: genHaosId('s'), cards: <HaosCard>[gridCard]),
    ],
  );
}
