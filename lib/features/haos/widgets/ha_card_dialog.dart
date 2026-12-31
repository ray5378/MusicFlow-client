import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/haos_strings.dart';
import '../logic/icon_map.dart';
import '../logic/icon_wall.dart';
import '../models/haos_models.dart';
import '../state/haos_controller.dart';
import 'entity_picker.dart';
import 'haos_cards.dart';
import 'haos_icon.dart';
import 'haos_inputs.dart';
import 'haos_ui.dart';
import 'icon_picker.dart';

/// 卡片配置弹窗（tile/button/entities/heading/camera）：镜像 Web 端 HaCardDialog.vue。
///
/// 左侧表单（实体 → 标题 → 图标/高度/颜色 → 显示项 → 互动 / 实体级自定义），
/// 右侧实时预览（不修改 store）；仅提交时写入卡片并把实体级自定义写入仪表板。
/// 提交成功返回新卡片，取消返回 null。
Future<HaosCard?> showHaCardDialog(
  BuildContext context, {
  required HaosStrings strings,
  required bool edit,
  required String cardType,
  HaosCard? card,
  List<String> initialEntities = const <String>[],
}) {
  return showDialog<HaosCard>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: false,
    builder: (dialogContext) => _HaCardDialog(
      strings: strings,
      edit: edit,
      cardType: cardType,
      card: card,
      initialEntities: initialEntities,
    ),
  );
}

class _ColorOption {
  const _ColorOption(this.value, this.labelKey);
  final String value;
  final String labelKey;
}

const List<_ColorOption> _colorOptions = <_ColorOption>[
  _ColorOption('state', 'haos.wall.colorState'),
  _ColorOption('none', 'haos.wall.colorNone'),
  _ColorOption('amber', 'haos.wall.colorAmber'),
  _ColorOption('red', 'haos.wall.colorRed'),
  _ColorOption('orange', 'haos.wall.colorOrange'),
  _ColorOption('green', 'haos.wall.colorGreen'),
  _ColorOption('blue', 'haos.wall.colorBlue'),
  _ColorOption('purple', 'haos.wall.colorPurple'),
  _ColorOption('cyan', 'haos.wall.colorCyan'),
  _ColorOption('custom', 'haos.wall.colorCustom'),
];

class _IconTarget {
  const _IconTarget.card() : kind = 'card', entityId = '';
  const _IconTarget.entity(this.entityId) : kind = 'entity';

  final String kind;
  final String entityId;
}

class _HaCardDialog extends ConsumerStatefulWidget {
  const _HaCardDialog({
    required this.strings,
    required this.edit,
    required this.cardType,
    this.card,
    this.initialEntities = const <String>[],
  });

  final HaosStrings strings;
  final bool edit;
  final String cardType;
  final HaosCard? card;
  final List<String> initialEntities;

  @override
  ConsumerState<_HaCardDialog> createState() => _HaCardDialogState();
}

class _HaCardDialogState extends ConsumerState<_HaCardDialog> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _customColorCtrl = TextEditingController();
  final Map<String, TextEditingController> _ovNameCtrls =
      <String, TextEditingController>{};
  final Map<String, HaosOverride> _entityOverrideDraft =
      <String, HaosOverride>{};
  final Map<String, String> _rowNames = <String, String>{};
  final Map<String, String> _rowIcons = <String, String>{};

  HaosCard? _draft;
  String _baseline = '';
  String _customColor = '';
  bool _enlarged = false;
  bool _submitting = false;

  HaosStrings get s => widget.strings;
  String get _type => _draft?.type ?? widget.cardType;
  List<String> get _entityIds => _draft?.entities ?? const <String>[];

  bool get _dirty => _draft != null && _snapshot() != _baseline;

  bool get _canSubmit {
    if (_draft == null) return false;
    if (_type == 'heading') return true;
    return _entityIds.isNotEmpty;
  }

  String _snapshot() =>
      jsonEncode(_draft?.toJson() ?? const <String, dynamic>{});

  @override
  void initState() {
    super.initState();
    _initDraft();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _customColorCtrl.dispose();
    for (final c in _ovNameCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _initDraft() {
    final HaosCard base;
    if (widget.edit && widget.card != null) {
      base = widget.card!.copy();
    } else {
      base = HaosCard(id: genHaosId('c'), type: widget.cardType)
        ..title = ''
        ..icon = ''
        ..showName = true
        ..showState = false
        ..showIcon = true
        ..iconHeight = 40
        ..color = 'state';
      if (widget.cardType != 'heading') {
        base.entities = List<String>.of(widget.initialEntities);
      }
    }
    _draft = base;
    _baseline = _snapshot();
    _entityOverrideDraft.clear();
    _rowNames.clear();
    _rowIcons.clear();
    final store = ref.read(haosControllerProvider);
    for (final id in base.entities ?? const <String>[]) {
      final ov = store.dashboard.entityOverrides[id];
      if (ov != null &&
          ((ov.name ?? '').isNotEmpty || (ov.icon ?? '').isNotEmpty)) {
        _entityOverrideDraft[id] = ov.copy();
      }
      final row = base.rows?[id];
      if (row?.name != null && row!.name!.isNotEmpty) {
        _rowNames[id] = row.name!;
      }
      if (row?.icon != null && row!.icon!.isNotEmpty) {
        _rowIcons[id] = row.icon!;
      }
    }
    for (final c in _ovNameCtrls.values) {
      c.dispose();
    }
    _ovNameCtrls.clear();
    _titleCtrl.text = base.title ?? '';
    final color = base.color ?? 'state';
    final isHex = RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color);
    _customColor = isHex ? color : '';
    _customColorCtrl.text = _customColor;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final size = MediaQuery.sizeOf(context);
    final maxWidth = _enlarged ? size.width - 16 : 980.0;
    final width = maxWidth > size.width - 16 ? size.width - 16 : maxWidth;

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
              _buildHeader(context),
              Divider(height: 1, color: colors.divider),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.all(context.musicFlowSpacing.sm),
                  child: _buildBody(context),
                ),
              ),
              Divider(height: 1, color: colors.divider),
              _buildFooter(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final typeLabel = s.t('haos.cards.$_type');
    return Padding(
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
              s.t('haos.wall.cardConfig', <String, String>{'type': typeLabel}),
              style: context.musicFlowTypography.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (MediaQuery.sizeOf(context).width >= 720)
            HaosChipButton(
              dense: true,
              label: _enlarged
                  ? s.t('haos.wall.shrink')
                  : s.t('haos.wall.enlarge'),
              onPressed: () => setState(() => _enlarged = !_enlarged),
            ),
          const SizedBox(width: 4),
          MusicFlowIconButton(
            icon: AppIcons.close,
            label: s.t('haos.editor.cancel'),
            onPressed: _onCancel,
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final form = _buildForm(context);
    final preview = _buildPreview(context);
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[form, const SizedBox(height: 14), preview],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(flex: 5, child: form),
        const SizedBox(width: 20),
        Expanded(flex: 4, child: preview),
      ],
    );
  }

  Widget _buildForm(BuildContext context) {
    final colors = context.musicFlowColors;
    final draft = _draft!;
    final entityIds = _entityIds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (_type != 'heading') ...<Widget>[
          HaosFieldLabel(s.t('haos.editor.entities')),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              HaosChipButton(
                dense: true,
                icon: 'mdi:plus',
                label: s.t('haos.editor.pickEntity'),
                onPressed: _openEntityPicker,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  entityIds.isEmpty
                      ? s.t('haos.editor.noEntity')
                      : entityIds.map(_entityLabel).join('、'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.musicFlowTypography.metadata.copyWith(
                    color: colors.muted,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          if (entityIds.length > 1) ...<Widget>[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final id in entityIds) _entityChip(context, id),
              ],
            ),
          ],
          const SizedBox(height: 12),
        ],
        HaosFieldLabel(s.t('haos.editor.title')),
        const SizedBox(height: 6),
        HaosTextInput(
          controller: _titleCtrl,
          hintText: s.t('haos.editor.titlePlaceholder'),
          maxLength: 100,
          onChanged: (v) => setState(() => draft.title = v),
        ),
        const SizedBox(height: 12),
        HaosFieldLabel(s.t('haos.editor.icon')),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.raised,
                borderRadius: context.musicFlowRadii.control,
                border: Border.all(color: colors.divider),
              ),
              child: HaosIcon(_cardIconPreview(), size: 22, color: colors.ink),
            ),
            const SizedBox(width: 8),
            HaosChipButton(
              dense: true,
              label: s.t('haos.editor.pickIcon'),
              onPressed: () => _openIconPicker(const _IconTarget.card()),
            ),
            if ((draft.icon ?? '').isNotEmpty) ...<Widget>[
              const SizedBox(width: 6),
              HaosChipButton(
                dense: true,
                label: s.t('haos.editor.restoreDefault'),
                onPressed: () => setState(() => draft.icon = ''),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: <Widget>[
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                HaosFieldLabel(s.t('haos.wall.iconHeight')),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    HaosChipButton(
                      dense: true,
                      label: '−',
                      onPressed: () => _stepIconHeight(-2),
                    ),
                    SizedBox(
                      width: 40,
                      child: Text(
                        '${draft.iconHeight ?? 40}',
                        textAlign: TextAlign.center,
                        style: context.musicFlowTypography.label,
                      ),
                    ),
                    HaosChipButton(
                      dense: true,
                      label: '+',
                      onPressed: () => _stepIconHeight(2),
                    ),
                  ],
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                HaosFieldLabel(s.t('haos.wall.color')),
                const SizedBox(height: 4),
                HaosSelect<String>(
                  width: 140,
                  value: _draftColorOption(),
                  options: <HaosSelectOption<String>>[
                    for (final o in _colorOptions)
                      HaosSelectOption(o.value, s.t(o.labelKey)),
                  ],
                  onChanged: _setColorOption,
                ),
              ],
            ),
            if (_draftColorOption() == 'custom')
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  HaosFieldLabel(s.t('haos.wall.colorCustom')),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: 110,
                    child: HaosTextInput(
                      controller: _customColorCtrl,
                      hintText: '#RRGGBB',
                      maxLength: 7,
                      onChanged: _onCustomColorChanged,
                    ),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: <Widget>[
            HaosSwitchRow(
              label: s.t('haos.wall.showName'),
              value: draft.showName != false,
              onChanged: (v) => setState(() => draft.showName = v),
            ),
            HaosSwitchRow(
              label: s.t('haos.wall.showState'),
              value: draft.showState == true,
              onChanged: (v) => setState(() => draft.showState = v),
            ),
            HaosSwitchRow(
              label: s.t('haos.wall.showIcon'),
              value: draft.showIcon != false,
              onChanged: (v) => setState(() => draft.showIcon = v),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _collapsible(
          context,
          title: s.t('haos.wall.interactions'),
          children: <Widget>[
            HaosFieldLabel(s.t('haos.wall.tapAction')),
            const SizedBox(height: 4),
            Text(
              s.t('haos.wall.tapAuto'),
              style: context.musicFlowTypography.metadata.copyWith(
                color: colors.muted,
                fontSize: 12,
              ),
            ),
          ],
        ),
        if (_type != 'heading' && entityIds.isNotEmpty)
          _collapsible(
            context,
            title: s.t('haos.editor.entityOverride'),
            children: <Widget>[
              for (final id in entityIds) _overrideRow(context, id),
            ],
          ),
      ],
    );
  }

  Widget _collapsible(
    BuildContext context, {
    required String title,
    required List<Widget> children,
  }) {
    final colors = context.musicFlowColors;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(top: 4, bottom: 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        shape: const Border(),
        collapsedShape: const Border(),
        iconColor: colors.muted,
        collapsedIconColor: colors.muted,
        title: Text(
          title,
          style: context.musicFlowTypography.label.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        children: children,
      ),
    );
  }

  Widget _entityChip(BuildContext context, String id) {
    final colors = context.musicFlowColors;
    final label = _entityLabel(id);
    return Container(
      padding: const EdgeInsets.only(left: 10, right: 4),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.controlBoundary),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.musicFlowTypography.metadata.copyWith(
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 2),
          MusicFlowPressable(
            onPressed: () => _removeEntity(id),
            borderRadius: BorderRadius.circular(999),
            minimumSize: const Size(22, 22),
            semanticLabel: '${s.t('haos.editor.removeEntity')} $label',
            child: SizedBox(
              width: 22,
              height: 22,
              child: Center(
                child: HaosIcon('mdi:close', size: 12, color: colors.muted),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _overrideRow(BuildContext context, String id) {
    final colors = context.musicFlowColors;
    final ov = _entityOverrideDraft[id];
    final ctrl = _ovNameCtrls.putIfAbsent(
      id,
      () => TextEditingController(text: _entityOverrideDraft[id]?.name ?? ''),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          HaosFieldLabel(
            '${s.t('haos.editor.entityOverrideName')} · ${_entityLabel(id)}',
          ),
          const SizedBox(height: 4),
          HaosTextInput(
            controller: ctrl,
            hintText: s.t('haos.editor.namePlaceholder'),
            onChanged: (v) => _setOverrideName(id, v),
          ),
          const SizedBox(height: 8),
          HaosFieldLabel(s.t('haos.editor.entityOverrideIcon')),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              HaosChipButton(
                dense: true,
                icon: _overrideIconPreview(id),
                label: s.t('haos.editor.pickIcon'),
                onPressed: () => _openIconPicker(_IconTarget.entity(id)),
              ),
              if (ov != null) ...<Widget>[
                const SizedBox(width: 6),
                HaosChipButton(
                  dense: true,
                  label: s.t('haos.editor.restoreDefault'),
                  onPressed: () {
                    setState(() {
                      _entityOverrideDraft.remove(id);
                      _ovNameCtrls[id]?.text = '';
                    });
                  },
                ),
              ],
            ],
          ),
          Divider(height: 16, color: colors.divider),
        ],
      ),
    );
  }

  Widget _buildPreview(BuildContext context) {
    final colors = context.musicFlowColors;
    final previewCard = _previewCard();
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
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: previewCard.type == 'tile' || previewCard.type == 'button'
                  ? SizedBox(
                      width: 132,
                      child: IconWallCell(
                        card: previewCard,
                        strings: s,
                        cellWidth: 132,
                        cellHeight: 132,
                        preview: true,
                      ),
                    )
                  : CardHost(
                      card: previewCard,
                      strings: s,
                      blockWidth: 300,
                      cellWidth: 96,
                      editing: false,
                      preview: true,
                      zoomable: false,
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    return Padding(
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
            onPressed: !_canSubmit || (widget.edit && !_dirty) || _submitting
                ? null
                : () => _onSubmit(context),
          ),
        ],
      ),
    );
  }

  // ---------- 数据辅助 ----------
  String _entityLabel(String id) {
    final e = ref.read(haosControllerProvider).entities[id];
    if (e == null) return id;
    return resolveEntityName(e, entityOverride: _entityOverrideDraft[id]);
  }

  HaosOverride? _cardRow(String id) {
    final name = _rowNames[id] ?? '';
    final icon = _rowIcons[id] ?? '';
    if (name.isEmpty && icon.isEmpty) return null;
    return HaosOverride(
      name: name.isEmpty ? null : name,
      icon: icon.isEmpty ? null : icon,
    );
  }

  String _cardIconPreview() {
    final draft = _draft;
    if (draft != null && (draft.icon ?? '').isNotEmpty) return draft.icon!;
    if (_entityIds.isNotEmpty) {
      final first = _entityIds.first;
      final e = ref.read(haosControllerProvider).entities[first];
      if (e != null) {
        return resolveEntityIcon(
          e,
          row: _cardRow(first),
          entityOverride: _entityOverrideDraft[first],
        );
      }
    }
    return 'mdi:home';
  }

  String _overrideIconPreview(String id) {
    final ov = _entityOverrideDraft[id];
    if (ov != null && (ov.icon ?? '').isNotEmpty) return ov.icon!;
    final e = ref.read(haosControllerProvider).entities[id];
    return e == null ? 'mdi:home' : domainDefaultIcon(e);
  }

  String _draftColorOption() {
    final c = _draft?.color ?? 'state';
    return _colorOptions.any((o) => o.value == c) ? c : 'custom';
  }

  HaosCard _previewCard() {
    final base = _draft;
    if (base == null) return HaosCard(id: 'preview', type: _type);
    final out = base.copy();
    final rows = <String, HaosOverride>{
      for (final e in (base.rows ?? const <String, HaosOverride>{}).entries)
        e.key: e.value.copy(),
    };
    for (final id in _entityIds) {
      final ov = _entityOverrideDraft[id];
      final hasOv =
          ov != null &&
          ((ov.name ?? '').isNotEmpty || (ov.icon ?? '').isNotEmpty);
      if (hasOv) {
        final existing = rows[id];
        rows[id] = HaosOverride(
          name: (ov.name ?? '').isNotEmpty ? ov.name : existing?.name,
          icon: (ov.icon ?? '').isNotEmpty ? ov.icon : existing?.icon,
        );
      } else if ((_rowNames[id] ?? '').isEmpty &&
          (_rowIcons[id] ?? '').isEmpty) {
        rows.remove(id);
      }
    }
    out.rows = rows;
    return out;
  }

  // ---------- 交互 ----------
  void _stepIconHeight(int delta) {
    final draft = _draft;
    if (draft == null) return;
    final cur = draft.iconHeight ?? 40;
    final next = (cur + delta).clamp(28, 64);
    setState(() => draft.iconHeight = next);
  }

  void _setColorOption(String? value) {
    final draft = _draft;
    if (draft == null || value == null) return;
    setState(() {
      if (value == 'custom') {
        draft.color = _customColor.isNotEmpty ? _customColor : '#FFAA00';
        _customColorCtrl.text = _customColor;
      } else {
        draft.color = value;
        _customColor = '';
        _customColorCtrl.text = '';
      }
    });
  }

  void _onCustomColorChanged(String v) {
    final draft = _draft;
    if (draft == null) return;
    setState(() {
      _customColor = v;
      if (RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(v)) {
        draft.color = v;
      }
    });
  }

  void _setOverrideName(String id, String value) {
    final existing = _entityOverrideDraft[id];
    if (value.isNotEmpty) {
      final ov = existing ?? HaosOverride();
      ov.name = value;
      _entityOverrideDraft[id] = ov;
    } else if (existing != null) {
      existing.name = null;
      if ((existing.icon ?? '').isEmpty) {
        _entityOverrideDraft.remove(id);
      }
    }
    setState(() {});
  }

  void _removeEntity(String id) {
    final draft = _draft;
    if (draft == null) return;
    setState(() {
      draft.entities = _entityIds.where((x) => x != id).toList();
    });
  }

  Future<void> _openEntityPicker() async {
    final ids = await showHaosEntityPicker(
      context,
      strings: s,
      multiple: _type == 'entities',
      selected: _entityIds,
      lockedIds: _type == 'entities' ? _entityIds : const <String>[],
    );
    if (!mounted || ids == null || ids.isEmpty) return;
    final draft = _draft;
    if (draft == null) return;
    setState(() {
      if (_type == 'entities') {
        final merged = <String>[..._entityIds];
        for (final id in ids) {
          if (!merged.contains(id)) merged.add(id);
        }
        draft.entities = merged;
      } else {
        draft.entities = <String>[ids.last];
      }
    });
  }

  Future<void> _openIconPicker(_IconTarget target) async {
    final state = ref.read(haosControllerProvider);
    final id = target.kind == 'card'
        ? (_entityIds.isNotEmpty ? _entityIds.first : '')
        : target.entityId;
    final entity = id.isEmpty ? null : state.entities[id];
    final current = target.kind == 'card'
        ? (_draft?.icon ?? '')
        : (_entityOverrideDraft[target.entityId]?.icon ?? '');
    final res = await showHaosIconPicker(
      context,
      strings: s,
      current: current,
      domain: entity?.domain ?? '',
      entity: entity,
    );
    if (!mounted || res == null) return;
    setState(() {
      if (target.kind == 'card') {
        _draft?.icon = res.icon ?? '';
      } else {
        final entityId = target.entityId;
        if (res.icon == null) {
          _entityOverrideDraft.remove(entityId);
        } else {
          final prev = _entityOverrideDraft[entityId];
          _entityOverrideDraft[entityId] = HaosOverride(
            name: prev?.name,
            icon: res.icon,
          );
        }
      }
    });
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

  void _onSubmit(BuildContext context) {
    final draft = _draft;
    if (draft == null || !_canSubmit) return;
    _submitting = true;
    final card = draft.copy();
    final title = (draft.title ?? '').trim();
    if (title.isEmpty) {
      card.title = null;
    } else {
      card.title = title;
    }
    if ((draft.icon ?? '').isEmpty) {
      card.icon = null;
    }
    if (_type == 'heading') {
      card.entities = null;
      card.rows = null;
    } else {
      card.entities = List<String>.of(_entityIds);
      final rows = <String, HaosOverride>{};
      final notifier = ref.read(haosControllerProvider.notifier);
      for (final id in _entityIds) {
        final ov = _entityOverrideDraft[id];
        if (ov != null &&
            ((ov.name ?? '').isNotEmpty || (ov.icon ?? '').isNotEmpty)) {
          notifier.setEntityOverride(id, ov);
        }
        final cleaned = cleanOverride(
          HaosOverride(name: _rowNames[id], icon: _rowIcons[id]),
        );
        if (cleaned != null) rows[id] = cleaned;
      }
      card.rows = rows.isEmpty ? null : rows;
    }
    // 清理保存时不应携带的空字段（toJson 已省略 title/icon 空串）。
    Navigator.of(context).pop(card);
  }
}
