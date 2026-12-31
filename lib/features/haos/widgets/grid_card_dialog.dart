import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/haos_strings.dart';
import '../logic/icon_map.dart';
import '../logic/icon_wall.dart';
import '../models/haos_models.dart';
import '../state/haos_controller.dart';
import 'ha_card_dialog.dart';
import 'haos_cards.dart';
import 'haos_icon.dart';
import 'haos_inputs.dart';
import 'haos_ui.dart';

class _GridDraft {
  _GridDraft({
    required this.id,
    required this.columns,
    required this.square,
    required this.cards,
  });

  final String id;
  int columns;
  bool square;
  final List<HaosCard> cards;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'columns': columns,
    'square': square,
    'cards': cards.map((c) => c.toJson()).toList(),
  };
}

/// 网格卡片配置弹窗：镜像 Web 端 GridCardDialog.vue。
///
/// 整张网格卡片是一个整体，内部只放 1×1 小按钮（tile/button）；支持列数 1-12、
/// 正方形开关、按钮上移/下移/编辑/删除与实时预览。提交返回卡片，取消返回 null。
Future<HaosCard?> showGridCardDialog(
  BuildContext context, {
  required HaosStrings strings,
  required bool edit,
  HaosCard? card,
}) {
  return showDialog<HaosCard>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: false,
    builder: (dialogContext) =>
        _GridCardDialog(strings: strings, edit: edit, card: card),
  );
}

class _GridCardDialog extends ConsumerStatefulWidget {
  const _GridCardDialog({required this.strings, required this.edit, this.card});

  final HaosStrings strings;
  final bool edit;
  final HaosCard? card;

  @override
  ConsumerState<_GridCardDialog> createState() => _GridCardDialogState();
}

class _GridCardDialogState extends ConsumerState<_GridCardDialog> {
  _GridDraft? _draft;
  String _baseline = '';
  bool _submitting = false;

  HaosStrings get s => widget.strings;

  bool get _dirty =>
      _draft != null && jsonEncode(_draft!.toJson()) != _baseline;

  @override
  void initState() {
    super.initState();
    _initDraft();
  }

  void _initDraft() {
    final _GridDraft base;
    if (widget.edit && widget.card != null) {
      final src = widget.card!.copy();
      base = _GridDraft(
        id: src.id,
        columns:
            (src.columns != null && src.columns! >= 1 && src.columns! <= 12)
            ? src.columns!
            : gridCardDefaultColumns,
        square: src.square != false,
        cards: (src.cards ?? const <HaosCard>[])
            .where((c) => c.type == 'tile' || c.type == 'button')
            .map((c) => c.copy())
            .toList(),
      );
    } else {
      base = _GridDraft(
        id: genHaosId('c'),
        columns: gridCardDefaultColumns,
        square: true,
        cards: <HaosCard>[],
      );
    }
    _draft = base;
    _baseline = jsonEncode(base.toJson());
  }

  HaosCard _previewCard() {
    final d = _draft;
    return HaosCard(id: d?.id ?? 'preview', type: 'grid')
      ..columns = d?.columns ?? gridCardDefaultColumns
      ..square = d?.square ?? true
      ..cards = (d?.cards ?? const <HaosCard>[]).map((c) => c.copy()).toList();
  }

  String _childEntityId(HaosCard child) {
    final list = child.entities;
    return (list == null || list.isEmpty) ? '' : list.first;
  }

  String _childLabel(HaosCard child) {
    final title = (child.title ?? '').trim();
    if (title.isNotEmpty) return title;
    final id = _childEntityId(child);
    if (id.isEmpty) return s.t('haos.cards.button');
    final state = ref.read(haosControllerProvider);
    final e = state.entities[id];
    if (e != null) {
      return resolveEntityName(
        e,
        row: child.rows?[id],
        entityOverride: state.dashboard.entityOverrides[id],
      );
    }
    return id;
  }

  String _childIcon(HaosCard child) {
    final cardIcon = normalizeIconRef(child.icon);
    if (cardIcon != null) return cardIcon;
    final id = _childEntityId(child);
    if (id.isNotEmpty) {
      final state = ref.read(haosControllerProvider);
      final e = state.entities[id];
      if (e != null) {
        return resolveEntityIcon(
          e,
          row: child.rows?[id],
          entityOverride: state.dashboard.entityOverrides[id],
        );
      }
    }
    return 'mdi:gesture-tap-button';
  }

  Future<void> _addChild() async {
    final card = await showHaCardDialog(
      context,
      strings: s,
      edit: false,
      cardType: 'tile',
    );
    if (!mounted || card == null) return;
    if (card.type != 'tile' && card.type != 'button') return;
    setState(() => _draft?.cards.add(card));
  }

  Future<void> _editChild(HaosCard child) async {
    final card = await showHaCardDialog(
      context,
      strings: s,
      edit: true,
      cardType: child.type == 'button' ? 'button' : 'tile',
      card: child.copy(),
    );
    if (!mounted || card == null) return;
    if (card.type != 'tile' && card.type != 'button') return;
    final draft = _draft;
    if (draft == null) return;
    final idx = draft.cards.indexWhere((c) => c.id == card.id);
    if (idx >= 0) {
      setState(() => draft.cards[idx] = card);
    }
  }

  void _moveChild(int idx, int dir) {
    final cards = _draft?.cards;
    if (cards == null) return;
    final target = idx + dir;
    if (idx < 0 ||
        idx >= cards.length ||
        target < 0 ||
        target >= cards.length) {
      return;
    }
    setState(() {
      final tmp = cards[idx];
      cards[idx] = cards[target];
      cards[target] = tmp;
    });
  }

  void _removeChild(int idx) {
    final cards = _draft?.cards;
    if (cards == null || idx < 0 || idx >= cards.length) return;
    setState(() => cards.removeAt(idx));
  }

  Future<void> _onCancel() async {
    if (_submitting) return;
    if (_dirty) {
      final ok = await haosConfirm(
        context,
        title: s.t('haos.editor.cancel'),
        message: s.t('haos.wall.unsavedChanges'),
        confirmLabel: s.t('haos.editor.cancel'),
        cancelLabel: s.t('haos.editor.done'),
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    Navigator.of(context).pop();
  }

  void _onSubmit() {
    final d = _draft;
    if (d == null) return;
    _submitting = true;
    final cols = d.columns.clamp(1, 12);
    final card = HaosCard(id: d.id, type: 'grid')
      ..columns = cols
      ..square = d.square
      ..cards = d.cards.map((c) => c.copy()).toList();
    Navigator.of(context).pop(card);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final size = MediaQuery.sizeOf(context);
    final width = size.width - 16 < 1000 ? size.width - 16 : 1000.0;
    final wide = size.width >= 760;
    final form = _buildForm(context);
    final preview = _buildPreview(context);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(8),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: width,
          maxHeight: size.height * 0.92,
        ),
        child: Material(
          color: colors.surface,
          borderRadius: context.musicFlowRadii.scene,
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: EdgeInsets.fromLTRB(
                  context.musicFlowSpacing.md,
                  context.musicFlowSpacing.xs,
                  context.musicFlowSpacing.xs,
                  context.musicFlowSpacing.xs,
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        s.t('haos.wall.gridConfigTitle'),
                        style: context.musicFlowTypography.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    MusicFlowIconButton(
                      icon: AppIcons.close,
                      label: s.t('haos.editor.cancel'),
                      onPressed: _onCancel,
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.divider),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.all(context.musicFlowSpacing.sm),
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Expanded(flex: 5, child: form),
                            const SizedBox(width: 20),
                            Expanded(flex: 4, child: preview),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            form,
                            const SizedBox(height: 14),
                            preview,
                          ],
                        ),
                ),
              ),
              Divider(height: 1, color: colors.divider),
              Padding(
                padding: EdgeInsets.all(context.musicFlowSpacing.sm),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    MusicFlowButton.ghost(
                      label: s.t('haos.editor.cancel'),
                      onPressed: _onCancel,
                    ),
                    const SizedBox(width: 8),
                    MusicFlowButton(
                      label: s.t('haos.editor.save'),
                      onPressed: (widget.edit && !_dirty) || _submitting
                          ? null
                          : _onSubmit,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final colors = context.musicFlowColors;
    final draft = _draft!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 14,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: <Widget>[
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                HaosFieldLabel(s.t('haos.wall.columns')),
                const SizedBox(height: 4),
                HaosSelect<int>(
                  width: 100,
                  value: draft.columns,
                  options: <HaosSelectOption<int>>[
                    for (var n = 1; n <= 12; n++)
                      HaosSelectOption<int>(n, '$n'),
                  ],
                  onChanged: (v) => setState(() {
                    if (v != null) draft.columns = v;
                  }),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: HaosSwitchRow(
                label: s.t('haos.wall.square'),
                value: draft.square,
                onChanged: (v) => setState(() => draft.square = v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: HaosFieldLabel(
                s.t('haos.wall.gridButtons', <String, String>{
                  'count': '${draft.cards.length}',
                }),
              ),
            ),
            HaosChipButton(
              dense: true,
              icon: 'mdi:plus',
              label: s.t('haos.wall.addButton'),
              onPressed: _addChild,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (draft.cards.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.raised,
              borderRadius: context.musicFlowRadii.surface,
              border: Border.all(color: colors.divider),
            ),
            child: Text(
              s.t('haos.wall.gridEmpty'),
              textAlign: TextAlign.center,
              style: context.musicFlowTypography.metadata.copyWith(
                color: colors.muted,
                fontSize: 12,
              ),
            ),
          )
        else
          Column(
            children: <Widget>[
              for (var i = 0; i < draft.cards.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _childRow(
                    context,
                    draft.cards[i],
                    i,
                    draft.cards.length,
                  ),
                ),
            ],
          ),
        const SizedBox(height: 10),
        Text(
          s.t('haos.wall.gridScopeHint'),
          style: context.musicFlowTypography.metadata.copyWith(
            color: colors.muted,
            fontSize: 12,
          ),
        ),
      ],
    );
  }

  Widget _childRow(BuildContext context, HaosCard child, int idx, int count) {
    final colors = context.musicFlowColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: context.musicFlowRadii.control,
        border: Border.all(color: colors.divider),
      ),
      child: Row(
        children: <Widget>[
          HaosIcon(_childIcon(child), size: 18, color: colors.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _childLabel(child),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.musicFlowTypography.label.copyWith(fontSize: 13),
            ),
          ),
          _childTool(
            context,
            'mdi:arrow-up',
            s.t('haos.wall.moveUpChild'),
            idx == 0 ? null : () => _moveChild(idx, -1),
          ),
          const SizedBox(width: 4),
          _childTool(
            context,
            'mdi:arrow-down',
            s.t('haos.wall.moveDownChild'),
            idx == count - 1 ? null : () => _moveChild(idx, 1),
          ),
          const SizedBox(width: 4),
          _childTool(
            context,
            'mdi:pencil-outline',
            s.t('haos.editor.editCard'),
            () => _editChild(child),
          ),
          const SizedBox(width: 4),
          _childTool(
            context,
            'mdi:trash-can-outline',
            s.t('haos.editor.delete'),
            () => _removeChild(idx),
            destructive: true,
          ),
        ],
      ),
    );
  }

  Widget _childTool(
    BuildContext context,
    String icon,
    String label,
    VoidCallback? onPressed, {
    bool destructive = false,
  }) {
    final colors = context.musicFlowColors;
    return Tooltip(
      message: label,
      child: MusicFlowPressable(
        onPressed: onPressed,
        borderRadius: BorderRadius.circular(999),
        minimumSize: const Size(28, 28),
        semanticLabel: label,
        child: Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.surface,
            shape: BoxShape.circle,
            border: Border.all(color: colors.controlBoundary),
          ),
          child: HaosIcon(
            icon,
            size: 15,
            color: onPressed == null
                ? colors.onDisabled
                : destructive
                ? colors.error
                : colors.ink,
          ),
        ),
      ),
    );
  }

  Widget _buildPreview(BuildContext context) {
    final colors = context.musicFlowColors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.canvas,
        borderRadius: context.musicFlowRadii.surface,
        border: Border.all(color: colors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          HaosFieldLabel(s.t('haos.wall.preview')),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final w =
                  constraints.maxWidth.isFinite && constraints.maxWidth > 0
                  ? constraints.maxWidth
                  : 320.0;
              return GridCard(
                card: _previewCard(),
                strings: s,
                blockWidth: w,
                preview: true,
              );
            },
          ),
        ],
      ),
    );
  }
}
